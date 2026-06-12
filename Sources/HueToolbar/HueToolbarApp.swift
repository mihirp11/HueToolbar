import AppKit
import SwiftUI
import Combine

@main
enum Main {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

/// Drives the menu-bar status item and the popover that hosts the SwiftUI UI.
/// Using AppKit's NSStatusItem + NSPopover (instead of SwiftUI's MenuBarExtra)
/// so the popover presents reliably even when launched unbundled via `swift run`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let state = AppState()
    private var cancellables = Set<AnyCancellable>()
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let root = ContentView().environmentObject(state)
        let hosting = NSHostingController(rootView: root)
        // Make the popover grow/shrink to fit the SwiftUI content's fitting size.
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        updateIcon(anyOn: false)

        // Reflect light state in the menu bar icon: filled when any room is on.
        state.$rooms
            .map { rooms in rooms.contains { $0.isOn } }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] anyOn in self?.updateIcon(anyOn: anyOn) }
            .store(in: &cancellables)

        configureLoginItemIfNeeded()

        Task { await state.bootstrap() }
    }

    /// Enable "Launch at Login" once, the first time the bundled app runs.
    /// Respects a later manual toggle-off (the flag stays set).
    private func configureLoginItemIfNeeded() {
        guard LoginItem.isAvailable else {
            NSLog("LoginItem: not a bundled .app, skipping auto-enable")
            return
        }
        let store = UserDefaults(suiteName: "HueToolbar") ?? .standard
        if !store.bool(forKey: "loginItemConfigured") {
            LoginItem.setEnabled(true)
            store.set(true, forKey: "loginItemConfigured")
        }
        NSLog("LoginItem: status=\(LoginItem.isEnabled ? "enabled" : "not enabled")")
    }

    private func updateIcon(anyOn: Bool) {
        let name = anyOn ? "lightbulb.fill" : "lightbulb"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Hue")
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            startClickMonitor()
            // Pull fresh on/off + brightness each time it opens so state isn't stale.
            Task { await state.refresh() }
        }
    }

    // Close the popover on any click outside the app. This is our own monitor rather
    // than relying on NSPopover's `.transient` behavior, which the SwiftUI Menu breaks.
    private func startClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }
    }

    private func stopClickMonitor() {
        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        stopClickMonitor()
    }
}
