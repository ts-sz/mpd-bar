import AppKit
import Combine
import MPDBarCore
import SwiftUI

@main
enum MPDBarMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var statusBar: StatusBarController!
    private var activateObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        installMainMenu()
        statusBar = StatusBarController(model: model)

        if let id = Bundle.main.bundleIdentifier {
            activateObserver = DistributedNotificationCenter.default().addObserver(
                forName: AppInstance.activateNotification,
                object: id,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.statusBar.showPanel()
                }
            }
        }

        // First run (no config yet): open Settings immediately so the user sees where to configure.
        if model.config == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.statusBar.showPanel()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBar.showPanel()
        return true
    }

    /// Standard App + Edit menu so Command-Q, Command-, and text field Copy/Paste/Undo work inside
    /// an `LSUIElement` menu bar app without a Dock menu bar.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit MPD Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    @objc private func openSettings() {
        model.editSettings()
        statusBar.showPanel()
    }
}

/// Native `NSStatusItem` + `NSPopover` controller:
/// - Left-click toggles the SwiftUI panel;
/// - Right-click (or Control-click) opens a fast native context menu;
/// - `showPanel()` opens the popover on CLI/Spotlight/Finder reopen, or falls back to a floating
///   panel near the top-right corner if the status bar item is occluded (notch overflow or bar manager).
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private let model: AppModel
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var fallbackPanel: NSPanel?
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        statusItem.autosaveName = "io.github.ts-sz.mpd-bar.statusitem"
        statusItem.behavior = []
        statusItem.isVisible = true

        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let host = NSHostingController(rootView: RootView().environmentObject(model))
        if #available(macOS 13.0, *) {
            host.sizingOptions = .preferredContentSize
        }
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        bindModel()
        updateButton()
    }

    private func bindModel() {
        model.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateButton() }
            .store(in: &cancellables)
        model.$stations
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateButton() }
            .store(in: &cancellables)
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let img = MenuBarIcon.image(model.iconBadge)
        if button.image !== img {
            button.image = img
        }
        let tip = model.menuBarTooltip
        if button.toolTip != tip {
            button.toolTip = tip
        }
        button.setAccessibilityLabel("MPD Bar, \(model.subtitle)")
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            if popover.isShown { popover.performClose(sender) }
            fallbackPanel?.close()
            showContextMenu(on: sender)
        } else {
            togglePanel()
        }
    }

    func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let panel = fallbackPanel, panel.isVisible {
            panel.close()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        statusItem.isVisible = true
        activateApp()

        if let button = statusItem.button,
           let win = button.window,
           win.occlusionState.contains(.visible),
           win.frame.width > 0 {
            fallbackPanel?.close()
            if !popover.isShown {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKey()
            }
            return
        }

        showFallbackPanel()
    }

    /// Safety net when macOS or a menu bar manager hides the status bar icon offscreen: opening
    /// `mpd-bar` from Terminal, Spotlight, or Raycast still surfaces the full player/settings UI.
    private func showFallbackPanel() {
        if popover.isShown { popover.performClose(nil) }
        let panel: NSPanel
        if let existing = fallbackPanel {
            panel = existing
        } else {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 360),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            p.title = "MPD Bar"
            p.isFloatingPanel = true
            p.level = .statusBar
            p.isReleasedWhenClosed = false
            p.delegate = self
            let host = NSHostingController(rootView: RootView().environmentObject(model))
            if #available(macOS 13.0, *) {
                host.sizingOptions = .preferredContentSize
            }
            p.contentViewController = host
            fallbackPanel = p
            panel = p
        }
        panel.layoutIfNeeded()
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let size = panel.frame.size
            let origin = NSPoint(x: vf.maxX - size.width - 16, y: vf.maxY - size.height - 8)
            panel.setFrameOrigin(origin)
        }
        model.isVisible = true
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: NSPopoverDelegate & NSWindowDelegate

    func popoverWillShow(_ notification: Notification) {
        model.isVisible = true
    }

    func popoverDidClose(_ notification: Notification) {
        if !(fallbackPanel?.isVisible ?? false) {
            model.isVisible = false
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let panel = fallbackPanel, (notification.object as? NSPanel) === panel, panel.isVisible {
            panel.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if !popover.isShown {
            model.isVisible = false
        }
    }

    // MARK: Right-click quick menu

    private func showContextMenu(on button: NSStatusBarButton) {
        let menu = NSMenu()

        let titleItem = NSMenuItem(title: "\(model.headline) — \(model.subtitle)", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        if model.copyableNowPlaying != nil {
            let copy = NSMenuItem(title: "Copy Now Playing", action: #selector(ctxCopyNowPlaying), keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)
        }

        menu.addItem(.separator())

        if model.config != nil {
            let playTitle = model.isPlaying ? "Pause" : "Play"
            let playItem = NSMenuItem(title: playTitle, action: #selector(ctxTogglePlay), keyEquivalent: "")
            playItem.target = self
            menu.addItem(playItem)

            let stopItem = NSMenuItem(title: "Stop", action: #selector(ctxStop), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)

            if !model.stations.isEmpty {
                let prevItem = NSMenuItem(title: "Previous Station", action: #selector(ctxPrev), keyEquivalent: "")
                prevItem.target = self
                menu.addItem(prevItem)

                let nextItem = NSMenuItem(title: "Next Station", action: #selector(ctxNext), keyEquivalent: "")
                nextItem.target = self
                menu.addItem(nextItem)

                let stationsMenu = NSMenu()
                for (idx, st) in model.stations.enumerated() {
                    let item = NSMenuItem(title: st.name, action: #selector(ctxPlayStation(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = idx
                    item.state = (st.uri == model.status.currentURI) ? .on : .off
                    stationsMenu.addItem(item)
                }
                let stationsRoot = NSMenuItem(title: "Stations", action: nil, keyEquivalent: "")
                stationsRoot.submenu = stationsMenu
                menu.addItem(stationsRoot)
            }

            if model.status.muted != nil {
                let muteTitle = model.isMuted ? "Unmute" : "Mute"
                let muteItem = NSMenuItem(title: muteTitle, action: #selector(ctxToggleMute), keyEquivalent: "")
                muteItem.target = self
                menu.addItem(muteItem)
            }

            menu.addItem(.separator())
        }

        let openItem = NSMenuItem(title: "Open Panel", action: #selector(ctxOpenPanel), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(ctxOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MPD Bar", action: #selector(ctxQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        button.highlight(true)
        defer { button.highlight(false) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func ctxCopyNowPlaying() { model.copyNowPlaying() }
    @objc private func ctxTogglePlay() { Task { await model.togglePlay() } }
    @objc private func ctxStop() { Task { await model.stop() } }
    @objc private func ctxPrev() { Task { await model.step(-1) } }
    @objc private func ctxNext() { Task { await model.step(1) } }
    @objc private func ctxToggleMute() { Task { await model.toggleMute() } }
    @objc private func ctxOpenPanel() {
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }
    @objc private func ctxOpenSettings() {
        model.editSettings()
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }
    @objc private func ctxQuit() { model.quit() }
    @objc private func ctxPlayStation(_ sender: NSMenuItem) {
        guard model.stations.indices.contains(sender.tag) else { return }
        let station = model.stations[sender.tag]
        Task { await model.play(station) }
    }
}

struct RootView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        Group {
            if m.showingSettings {
                SettingsView()
            } else {
                PlayerView()
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
