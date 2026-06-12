import Foundation
import SwiftUI

/// High-level connection phases driving which UI is shown.
enum ConnectionPhase: Equatable {
    case needsBridge          // no saved credentials
    case discovering          // looking for a bridge
    case awaitingLinkButton   // found bridge, waiting for the user to press the button
    case connected            // paired and loaded
    case error(String)
}

@MainActor
final class AppState: ObservableObject {
    @Published var phase: ConnectionPhase = .needsBridge
    @Published var rooms: [Room] = []
    @Published var manualIP: String = ""
    @Published var isLoading = false
    @Published var expandedRoomID: String?
    /// The last scene applied (via this app) per room, used to highlight the active tile.
    @Published var activeSceneByRoom: [String: String] = [:]

    /// Whether any room currently has lights on (drives the menu bar icon).
    var anyLightsOn: Bool { rooms.contains { $0.isOn } }

    /// The whole-home grouped_light id (used by "All Off").
    private var allLightsGroupID: String?

    // Lookup maps for routing live events to rooms.
    private var glToRoom: [String: String] = [:]      // grouped_light id -> room id
    private var sceneToRoom: [String: String] = [:]   // scene id -> room id
    private var eventTask: Task<Void, Never>?

    // Pinned suite so saved credentials persist regardless of how the app is
    // launched (unbundled `swift run` or the bundled .app with its own bundle id).
    private let defaults = UserDefaults(suiteName: "HueToolbar") ?? .standard
    private var savedIP: String? {
        get { defaults.string(forKey: "hue.ip") }
        set { defaults.setValue(newValue, forKey: "hue.ip") }
    }
    private var savedUsername: String? {
        get { defaults.string(forKey: "hue.username") }
        set { defaults.setValue(newValue, forKey: "hue.username") }
    }

    private var client: HueClient? {
        guard let ip = savedIP, let user = savedUsername else { return nil }
        return HueClient(ip: ip, username: user)
    }

    // MARK: Lifecycle

    func bootstrap() async {
        if client != nil {
            await refresh()
        } else {
            phase = .needsBridge
        }
    }

    // MARK: Pairing flow

    /// Discovers a bridge (or uses the manually entered IP) and pairs with it,
    /// polling until the user presses the physical link button.
    func startPairing() async {
        phase = .discovering
        let ip: String
        do {
            if !manualIP.trimmingCharacters(in: .whitespaces).isEmpty {
                ip = manualIP.trimmingCharacters(in: .whitespaces)
            } else {
                ip = try await HueClient.discoverBridgeIP()
            }
        } catch {
            phase = .error((error as? HueError)?.errorDescription ?? error.localizedDescription)
            return
        }

        phase = .awaitingLinkButton
        // Poll for up to ~40 seconds.
        for _ in 0..<40 {
            do {
                let username = try await HueClient.pair(ip: ip)
                savedIP = ip
                savedUsername = username
                await refresh()
                return
            } catch HueError.linkButtonNotPressed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            } catch {
                phase = .error((error as? HueError)?.errorDescription ?? error.localizedDescription)
                return
            }
        }
        phase = .error("Timed out waiting for the link button. Try again.")
    }

    func forget() {
        eventTask?.cancel()
        eventTask = nil
        savedIP = nil
        savedUsername = nil
        rooms = []
        activeSceneByRoom = [:]
        manualIP = ""
        phase = .needsBridge
    }

    // MARK: Live updates (Server-Sent Events — no polling)

    /// Opens the bridge's event stream once; it self-reconnects until forgotten.
    private func ensureEventStream() {
        guard eventTask == nil, let ip = savedIP, let key = savedUsername else { return }
        eventTask = Task { [weak self] in
            await self?.runEventStream(ip: ip, key: key)
        }
    }

    /// Long-lived SSE connection. Runs off the main actor; applies updates on it.
    nonisolated private func runEventStream(ip: String, key: String) async {
        let url = URL(string: "https://\(ip)/eventstream/clip/v2")!
        while !Task.isCancelled {
            do {
                var req = URLRequest(url: url)
                req.setValue(key, forHTTPHeaderField: "hue-application-key")
                req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await BridgeSession.shared.bytes(for: req)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw HueError.badResponse }

                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    guard line.hasPrefix("data:") else { continue }   // skip ": hi" keep-alives, id: lines
                    let json = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
                    guard let data = json.data(using: .utf8),
                          let events = try? JSONDecoder().decode([V2Event].self, from: data) else { continue }
                    let updates = events.flatMap { $0.data }
                    await applyEvents(updates)
                }
            } catch {
                // Connection dropped (sleep/network) — fall through and reconnect.
            }
            if Task.isCancelled { break }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    /// Applies pushed resource updates to the UI state.
    private func applyEvents(_ updates: [V2Update]) {
        for u in updates {
            switch u.type {
            case "grouped_light":
                guard let roomID = glToRoom[u.id] else { continue }
                mutate(roomID) { room in
                    if let on = u.on?.on { room.isOn = on }
                    if let b = u.dimming?.brightness { room.brightness = b / 100.0 }
                }
                if u.on?.on == false { activeSceneByRoom[roomID] = nil }

            case "scene":
                guard let active = u.status?.active,
                      let roomID = u.group?.rid ?? sceneToRoom[u.id] else { continue }
                if active != "inactive" {
                    activeSceneByRoom[roomID] = u.id
                } else if activeSceneByRoom[roomID] == u.id {
                    activeSceneByRoom[roomID] = nil
                }

            default:
                break
            }
        }
    }

    // MARK: Data

    func refresh(showLoading: Bool = true) async {
        guard let client else { phase = .needsBridge; return }
        if showLoading { isLoading = true }
        defer { if showLoading { isLoading = false } }
        do {
            let snapshot = try await client.fetchSnapshot()
            rooms = snapshot.rooms
            allLightsGroupID = snapshot.allLightsGroupID
            // Active scene comes straight from the bridge, so scenes set from any
            // device (e.g. your phone) are reflected here.
            activeSceneByRoom = snapshot.activeScenes

            var gl: [String: String] = [:]
            var sc: [String: String] = [:]
            for room in snapshot.rooms {
                if let id = room.groupedLightID { gl[id] = room.id }
                for scene in room.scenes { sc[scene.id] = room.id }
            }
            glToRoom = gl
            sceneToRoom = sc

            phase = .connected
            ensureEventStream()   // keep live updates flowing
        } catch {
            phase = .error((error as? HueError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: Expansion

    func toggleExpanded(_ room: Room) {
        if expandedRoomID == room.id {
            expandedRoomID = nil
        } else {
            expandedRoomID = room.id
        }
        // Revalidate live state on every expand/collapse so the active scene and
        // brightness stay consistent. Silent — no header spinner flicker.
        Task { await refresh(showLoading: false) }
    }

    // MARK: Actions (optimistic UI)

    func applyScene(_ scene: HueScene, in room: Room) {
        // Reflect the scene's brightness + active state immediately.
        mutate(room.id) { room in
            room.isOn = true
            if let b = scene.brightness { room.brightness = b }
        }
        activeSceneByRoom[room.id] = scene.id
        run { try await $0.applyScene(sceneID: scene.id) }
    }

    func togglePower(_ room: Room) {
        guard let glID = room.groupedLightID else { return }
        let newValue = !room.isOn
        mutate(room.id) { $0.isOn = newValue }
        if !newValue { activeSceneByRoom[room.id] = nil }
        run { try await $0.setPower(newValue, groupedLight: glID) }
    }

    func setBrightness(_ value: Double, for room: Room) {
        guard let glID = room.groupedLightID else { return }
        mutate(room.id) { $0.brightness = value; $0.isOn = true }
        run { try await $0.setBrightness(value, groupedLight: glID) }
    }

    func allOff() {
        for i in rooms.indices { rooms[i].isOn = false }
        activeSceneByRoom = [:]
        guard let glID = allLightsGroupID else { return }
        run { try await $0.allOff(groupedLight: glID) }
    }

    // MARK: Helpers

    private func mutate(_ roomID: String, _ change: (inout Room) -> Void) {
        guard let i = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        change(&rooms[i])
    }

    private func run(_ work: @escaping @Sendable (HueClient) async throws -> Void) {
        guard let client else { return }
        Task {
            do { try await work(client) }
            catch {
                phase = .error((error as? HueError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}
