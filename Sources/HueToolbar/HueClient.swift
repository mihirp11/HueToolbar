import Foundation

/// Errors surfaced to the UI.
enum HueError: LocalizedError {
    case noBridgeFound
    case linkButtonNotPressed
    case bridge(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .noBridgeFound:
            return "No Hue bridge found on your network. Enter its IP address manually."
        case .linkButtonNotPressed:
            return "Press the round button on top of the bridge, then try again."
        case .bridge(let msg):
            return msg
        case .badResponse:
            return "The bridge returned an unexpected response."
        }
    }
}

/// Talks to a Philips Hue bridge. Pairing/discovery use the v1 HTTP endpoint;
/// all reads and control use the CLIP v2 API over HTTPS.
struct HueClient: Sendable {
    let ip: String
    let username: String   // the application key (`hue-application-key`)

    private var v2Base: URL { URL(string: "https://\(ip)/clip/v2/resource")! }

    // MARK: Discovery & pairing (static — no key yet)

    /// Returns the IP of the first bridge found via the cloud discovery endpoint.
    static func discoverBridgeIP() async throws -> String {
        let url = URL(string: "https://discovery.meethue.com/")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let bridges = try JSONDecoder().decode([DiscoveredBridge].self, from: data)
        guard let first = bridges.first else { throw HueError.noBridgeFound }
        return first.internalipaddress
    }

    /// Creates an application key (works for both v1 and v2). Throws
    /// `.linkButtonNotPressed` until the user presses the physical link button.
    static func pair(ip: String, appName: String = "hue-toolbar#mac") async throws -> String {
        // The key-creation endpoint is served over HTTPS on the bridge.
        let url = URL(string: "https://\(ip)/api")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["devicetype": appName])

        let (data, _) = try await BridgeSession.shared.data(for: req)
        let results = try JSONDecoder().decode([PairingResponse].self, from: data)
        guard let first = results.first else { throw HueError.badResponse }
        if let username = first.success?.username { return username }
        if let err = first.error {
            if err.type == 101 { throw HueError.linkButtonNotPressed }
            throw HueError.bridge(err.description)
        }
        throw HueError.badResponse
    }

    // MARK: Reading state (v2)

    /// Reads rooms + zones, their grouped-light state, and all scenes (with colors and
    /// active status) in one pass.
    func fetchSnapshot() async throws -> HueSnapshot {
        async let roomsData = getV2("room")
        async let zonesData = getV2("zone")
        async let glData = getV2("grouped_light")
        async let scenesData = getV2("scene")

        let decoder = JSONDecoder()
        let rooms = try decoder.decode(V2List<V2Group>.self, from: try await roomsData).data
        let zones = try decoder.decode(V2List<V2Group>.self, from: try await zonesData).data
        let lights = try decoder.decode(V2List<V2GroupedLight>.self, from: try await glData).data
        let scenes = try decoder.decode(V2List<V2Scene>.self, from: try await scenesData).data

        // Index grouped lights, and find the whole-home group (owner = bridge_home).
        var glByID: [String: V2GroupedLight] = [:]
        var allLightsGroupID: String?
        for gl in lights {
            glByID[gl.id] = gl
            if gl.owner.rtype == "bridge_home" { allLightsGroupID = gl.id }
        }

        // Bucket scenes by their owning room/zone; track the active one per group.
        var scenesByGroup: [String: [HueScene]] = [:]
        var activeScenes: [String: String] = [:]
        for s in scenes {
            let preview = Self.preview(of: s)
            scenesByGroup[s.group.rid, default: []].append(
                HueScene(id: s.id, name: s.metadata.name, colors: preview.colors, brightness: preview.brightness)
            )
            if let active = s.status?.active, active != "inactive" {
                activeScenes[s.group.rid] = s.id
            }
        }
        for key in scenesByGroup.keys {
            scenesByGroup[key]?.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        let result: [Room] = (rooms + zones).map { group in
            let glRef = group.services.first { $0.rtype == "grouped_light" }
            let gl = glRef.flatMap { glByID[$0.rid] }
            return Room(
                id: group.id,
                name: group.metadata.name,
                isOn: gl?.on?.on ?? false,
                brightness: (gl?.dimming?.brightness ?? 0) / 100.0,
                scenes: scenesByGroup[group.id] ?? [],
                groupedLightID: glRef?.rid
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        return HueSnapshot(rooms: result, allLightsGroupID: allLightsGroupID, activeScenes: activeScenes)
    }

    /// Builds preview colors + representative brightness from a scene's actions.
    private static func preview(of scene: V2Scene) -> (colors: [SwatchColor], brightness: Double?) {
        var colors: [SwatchColor] = []
        var briSum = 0.0
        var briCount = 0
        for entry in scene.actions {
            let a = entry.action
            if a.on?.on == false { continue }
            if let xy = a.color?.xy {
                colors.append(HueColor.fromXY(x: xy.x, y: xy.y))
            } else if let mirek = a.color_temperature?.mirek {
                colors.append(HueColor.fromMired(mirek))
            }
            if let b = a.dimming?.brightness { briSum += b; briCount += 1 }
        }
        let brightness = briCount > 0 ? (briSum / Double(briCount)) / 100.0 : nil
        return (colors, brightness)
    }

    // MARK: Actions (v2)

    func applyScene(sceneID: String) async throws {
        try await putV2("scene/\(sceneID)", body: ["recall": ["action": "active"]])
    }

    func setPower(_ on: Bool, groupedLight id: String) async throws {
        try await putV2("grouped_light/\(id)", body: ["on": ["on": on]])
    }

    /// brightness is 0...1; v2 expects a 0...100 percentage.
    func setBrightness(_ value: Double, groupedLight id: String) async throws {
        let pct = max(1, min(100, value * 100))
        try await putV2("grouped_light/\(id)", body: ["on": ["on": true], "dimming": ["brightness": pct]])
    }

    func allOff(groupedLight id: String) async throws {
        try await putV2("grouped_light/\(id)", body: ["on": ["on": false]])
    }

    // MARK: Plumbing

    private func getV2(_ path: String) async throws -> Data {
        var req = URLRequest(url: v2Base.appendingPathComponent(path))
        req.setValue(username, forHTTPHeaderField: "hue-application-key")
        let (data, _) = try await BridgeSession.shared.data(for: req)
        return data
    }

    private func putV2(_ path: String, body: [String: Any]) async throws {
        var req = URLRequest(url: v2Base.appendingPathComponent(path))
        req.httpMethod = "PUT"
        req.setValue(username, forHTTPHeaderField: "hue-application-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await BridgeSession.shared.data(for: req)
        // v2 reports problems in an `errors` array; surface the first description.
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errors = obj["errors"] as? [[String: Any]],
           let first = errors.first,
           let desc = first["description"] as? String {
            throw HueError.bridge(desc)
        }
    }
}
