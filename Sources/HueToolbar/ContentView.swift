import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            switch state.phase {
            case .needsBridge, .discovering, .awaitingLinkButton:
                SetupView()
            case .error(let message):
                ErrorView(message: message)
            case .connected:
                roomList
            }

            Divider()
            footer
        }
        .frame(width: 300)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
            Text("Hue").font(.headline)
            Spacer()
            if state.isLoading {
                ProgressView().controlSize(.small)
            } else if case .connected = state.phase {
                Button {
                    Task { await state.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: Rooms

    private var roomList: some View {
        Group {
            if state.rooms.isEmpty {
                Text("No rooms found on this bridge.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(state.rooms) { room in
                            RoomDisclosure(room: room)
                            Divider()
                        }
                    }
                }
                // A ScrollView's ideal height is ambiguous, which leaves the hosting
                // popover under-sized. Give it a definite, capped height that accounts
                // for the currently expanded room (scroll past the cap).
                .frame(height: listHeight)
            }
        }
    }

    /// Estimated height: collapsed headers, plus the expanded room's slider + scene grid.
    private var listHeight: CGFloat {
        var h: CGFloat = 0
        for room in state.rooms {
            h += 45            // header row
            if state.expandedRoomID == room.id {
                h += 44        // brightness slider area
                if room.scenes.isEmpty {
                    h += 30
                } else {
                    let rows = CGFloat((room.scenes.count + 1) / 2)
                    h += rows * 60 + 4
                }
            }
            h += 1             // divider
        }
        return min(560, h + 4)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if case .connected = state.phase {
                Button(role: .destructive) {
                    state.allOff()
                } label: {
                    Label("All Off", systemImage: "moon.fill")
                }
                .buttonStyle(.borderless)
            }
            Spacer()
            Menu {
                if LoginItem.isAvailable {
                    Button {
                        LoginItem.setEnabled(!LoginItem.isEnabled)
                    } label: {
                        if LoginItem.isEnabled {
                            Label("Launch at Login", systemImage: "checkmark")
                        } else {
                            Text("Launch at Login")
                        }
                    }
                }
                if case .connected = state.phase {
                    Button("Forget Bridge…") { state.forget() }
                }
                Button("Quit Hue Toolbar") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - Room (collapsible)

struct RoomDisclosure: View {
    @EnvironmentObject private var state: AppState
    let room: Room
    @State private var draftBrightness: Double = 0

    private var isExpanded: Bool { state.expandedRoomID == room.id }

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded { expandedBody }
        }
    }

    // Tap anywhere on the header (except the toggle) to expand/collapse.
    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
            Image(systemName: room.isOn ? "lightbulb.fill" : "lightbulb")
                .font(.system(size: 12))
                .foregroundStyle(room.isOn ? .yellow : .secondary)
            Text(room.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(room.isOn ? .primary : .secondary)
            Spacer()
            Toggle("", isOn: Binding(
                get: { room.isOn },
                set: { _ in state.togglePower(room) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.18)) { state.toggleExpanded(room) }
        }
    }

    private var expandedBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sun.min").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(
                    value: $draftBrightness,
                    in: 0...1,
                    onEditingChanged: { editing in
                        if !editing { state.setBrightness(draftBrightness, for: room) }
                    }
                )
                .controlSize(.mini)
                .disabled(!room.isOn)
                Image(systemName: "sun.max").font(.system(size: 12)).foregroundStyle(.secondary)
            }

            if room.scenes.isEmpty {
                Text("No scenes for this room")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(room.scenes) { scene in
                        SceneTile(
                            scene: scene,
                            isActive: room.isOn && state.activeSceneByRoom[room.id] == scene.id
                        ) {
                            state.applyScene(scene, in: room)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .onAppear { draftBrightness = room.brightness }
        .onChange(of: room.brightness) { new in draftBrightness = new }
    }
}

// MARK: - Scene preview tile

struct SceneTile: View {
    let scene: HueScene
    var isActive: Bool = false
    let action: () -> Void

    private var colors: [Color] {
        scene.colors.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                gradient
                // Scrim so the label stays legible over bright pastels.
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                Text(scene.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 6)

                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .shadow(radius: 1.5)
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .frame(height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(
                        isActive ? Color.white : Color.white.opacity(0.12),
                        lineWidth: isActive ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .help(scene.name)
    }

    @ViewBuilder private var gradient: some View {
        if colors.isEmpty {
            // Not yet loaded / unknown — neutral placeholder.
            LinearGradient(
                colors: [Color(white: 0.34), Color(white: 0.2)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        } else if colors.count == 1 {
            LinearGradient(
                colors: [colors[0], colors[0].opacity(0.6)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        } else {
            LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
        }
    }
}

// MARK: - Setup / pairing

struct SetupView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 12) {
            switch state.phase {
            case .awaitingLinkButton:
                Image(systemName: "button.programmable")
                    .font(.system(size: 28))
                    .foregroundStyle(.yellow)
                Text("Press the round link button\non top of your Hue bridge")
                    .multilineTextAlignment(.center)
                    .font(.callout)
                ProgressView().controlSize(.small)
            case .discovering:
                ProgressView("Looking for your bridge…")
                    .controlSize(.small)
            default:
                Image(systemName: "wifi.router")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text("Connect to your Hue bridge")
                    .font(.headline)
                Text("Leave blank to search automatically, or enter the bridge IP.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                TextField("Bridge IP (optional)", text: $state.manualIP)
                    .textFieldStyle(.roundedBorder)
                Button("Connect") {
                    Task { await state.startPairing() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Error

struct ErrorView: View {
    @EnvironmentObject private var state: AppState
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 24))
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
            HStack {
                Button("Try Again") { Task { await state.bootstrap() } }
                Button("Set Up Again") { state.forget() }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }
}
