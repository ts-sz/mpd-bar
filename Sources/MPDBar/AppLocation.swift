import AppKit
import Foundation

/// Checks whether the app runs from `/Applications` or `~/Applications`, and installs it there
/// when launched from a temporary build or Cellar path. macOS Login Items (`SMAppService`) and
/// macOS 27 native menu bar visibility both require a stable bundle inside an Applications folder.
@MainActor
enum AppLocation {
    static var currentBundleURL: URL {
        Bundle.main.bundleURL.resolvingSymlinksInPath()
    }

    static func isInApplicationsFolder(_ url: URL? = nil) -> Bool {
        let resolved = (url ?? currentBundleURL).resolvingSymlinksInPath().path
        if resolved.hasPrefix("/Applications/") { return true }
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .resolvingSymlinksInPath().path
        return resolved.hasPrefix(userApps + "/")
    }

    static var preferredDestinationURL: URL {
        let fm = FileManager.default
        let sysApps = "/Applications"
        let sysDest = URL(fileURLWithPath: sysApps, isDirectory: true).appendingPathComponent("MPDBar.app")
        if fm.fileExists(atPath: sysDest.path) {
            if fm.isWritableFile(atPath: sysDest.path) && fm.isWritableFile(atPath: sysApps) {
                return sysDest
            }
        } else if fm.isWritableFile(atPath: sysApps) {
            return sysDest
        }
        return fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("MPDBar.app")
    }

    static func installToApplicationsAndRelaunch() throws {
        let src = Bundle.main.bundleURL
        guard src.pathExtension == "app" else {
            throw NSError(domain: "MPDBar.AppLocation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Not running from an .app bundle."])
        }
        let fm = FileManager.default
        let dest = preferredDestinationURL
        let parent = dest.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let tmp = parent.appendingPathComponent(".MPDBar.app.\(ProcessInfo.processInfo.processIdentifier).tmp")
        try? fm.removeItem(at: tmp)

        let cp = Process()
        cp.executableURL = URL(fileURLWithPath: "/bin/cp")
        cp.arguments = ["-RX", src.path, tmp.path]
        try cp.run()
        cp.waitUntilExit()
        guard cp.terminationStatus == 0 else {
            try? fm.removeItem(at: tmp)
            throw NSError(domain: "MPDBar.AppLocation", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot copy bundle to \(parent.path)."])
        }

        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-cr", tmp.path]
        try? xattr.run()
        xattr.waitUntilExit()

        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "-s", "-", tmp.path]
        try sign.run()
        sign.waitUntilExit()

        if (try? fm.attributesOfItem(atPath: dest.path)) != nil {
            try? fm.removeItem(at: dest)
        }
        try fm.moveItem(at: tmp, to: dest)

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: dest, configuration: config) { _, _ in
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

/// Coordinates single-instance execution across launches:
/// - If an `/Applications` copy starts while an older non-Applications copy (e.g. Homebrew Cellar)
///   is still running, the `/Applications` copy terminates the stale one and takes over.
/// - Otherwise, a second launch asks the running instance to open its panel and exits cleanly.
@MainActor
enum AppInstance {
    static let activateNotification = Notification.Name("io.github.ts-sz.mpd-bar.activatePanel")

    static func handoffOrTakeOver() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return }

        let iAmInApps = AppLocation.isInApplicationsFolder()
        let allOthersOutsideApps = others.allSatisfy { other in
            guard let url = other.bundleURL else { return true }
            return !AppLocation.isInApplicationsFolder(url)
        }

        if iAmInApps && allOthersOutsideApps {
            for other in others {
                other.terminate()
            }
            let deadline = Date().addingTimeInterval(0.8)
            while Date() < deadline && others.contains(where: { !$0.isTerminated }) {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
            for other in others where !other.isTerminated {
                other.forceTerminate()
            }
            return
        }

        DistributedNotificationCenter.default().postNotificationName(
            activateNotification,
            object: id,
            userInfo: nil,
            deliverImmediately: true
        )
        exit(0)
    }
}
