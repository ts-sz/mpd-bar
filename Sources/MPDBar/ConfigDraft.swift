import MPDBarCore
import SwiftUI

/// One connection preset of the Settings panel. Each mode maps to a shape of the config file:
/// Cloudflare Access and Mopidy direct both write a `mopidy` section, MPD writes the `mpd` one.
enum ConnectionMode: String, CaseIterable, Identifiable {
    case cloudflare, mopidyDirect, mpd

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cloudflare: return "Cloudflare"
        case .mopidyDirect: return "Direct"
        case .mpd: return "MPD"
        }
    }
}

/// Editable fields for a single server profile inside `ConfigDraft`.
struct ProfileDraft: Equatable, Identifiable {
    var id = UUID()
    var name: String = "Default"
    var mode: ConnectionMode = .cloudflare
    var serverURL = ""
    var clientID = ""
    var clientSecret = ""
    var mpdHost = ""
    var mpdPort = ""
    var mpdPassword = ""
    var playlist = ""

    init(name: String = "Default") {
        self.name = name
    }

    init(from profile: AppConfig.Profile) {
        name = profile.name
        playlist = profile.playlist
        if profile.backend == .mpd, let d = profile.mpd {
            mode = .mpd
            mpdHost = d.host
            mpdPort = d.port.map(String.init) ?? ""
            mpdPassword = d.password ?? ""
        } else if let m = profile.mopidy {
            mode = m.cloudflareAccess == nil ? .mopidyDirect : .cloudflare
            serverURL = m.url
            clientID = m.cloudflareAccess?.clientId ?? ""
            clientSecret = m.cloudflareAccess?.clientSecret ?? ""
        } else if let d = profile.mpd {
            mode = .mpd
            mpdHost = d.host
            mpdPort = d.port.map(String.init) ?? ""
            mpdPassword = d.password ?? ""
        }
    }

    func toProfile(requirePlaylist: Bool = true) throws -> AppConfig.Profile {
        func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let cleanName = trim(name).isEmpty ? "Default" : trim(name)
        let profile: AppConfig.Profile
        switch mode {
        case .cloudflare, .mopidyDirect:
            var m = AppConfig.Mopidy(url: trim(serverURL))
            if mode == .cloudflare {
                m.cloudflareAccess = AppConfig.CloudflareAccess(clientId: trim(clientID),
                                                                clientSecret: trim(clientSecret))
            }
            profile = AppConfig.Profile(name: cleanName, backend: .mopidy, playlist: trim(playlist), mopidy: m)
        case .mpd:
            let portText = trim(mpdPort)
            guard portText.isEmpty || Int(portText) != nil else {
                throw ConfigError.invalid("\"mpd.port\" should be a number.")
            }
            let password = trim(mpdPassword)
            profile = AppConfig.Profile(
                name: cleanName,
                backend: .mpd,
                playlist: trim(playlist),
                mpd: AppConfig.MPD(host: trim(mpdHost),
                                   port: portText.isEmpty ? nil : Int(portText),
                                   password: password.isEmpty ? nil : password)
            )
        }
        try profile.validate(requirePlaylist: requirePlaylist)
        return profile
    }
}

/// Built-in presets shown in the Global Shortcut picker; custom strings in `config.json` are kept.
enum HotKeyPreset {
    static let options: [(label: String, value: String)] = [
        ("Off", ""),
        ("⌥⌘M", "opt+cmd+m"),
        ("⌃⌥M", "ctrl+opt+m"),
        ("⇧⌘M", "shift+cmd+m"),
        ("⌥⌘R", "opt+cmd+r"),
    ]
}

/// Editable copy of the config shown in the Settings panel. A reference type holding every
/// field, so no view mutates its own stored state. The config file stays the single store:
/// saving writes it through `ConfigFile` and the app reloads from disk, so hand edits and
/// panel edits can never diverge.
@MainActor
final class ConfigDraft: ObservableObject {
    @Published var profiles: [ProfileDraft] = [ProfileDraft()]
    @Published var selectedIndex: Int = 0
    @Published var usesMultiProfile = false

    // Desktop integration options (stored in config.json when enabled).
    @Published var scrollVolume = false
    @Published var mediaKeys = false
    @Published var hotkey = ""

    var current: ProfileDraft {
        get {
            let idx = profiles.indices.contains(selectedIndex) ? selectedIndex : 0
            return profiles[idx]
        }
        set {
            let idx = profiles.indices.contains(selectedIndex) ? selectedIndex : 0
            if profiles.indices.contains(idx) {
                profiles[idx] = newValue
            }
        }
    }

    var profileName: String {
        get { current.name }
        set { current.name = newValue }
    }
    var mode: ConnectionMode {
        get { current.mode }
        set { current.mode = newValue }
    }
    var serverURL: String {
        get { current.serverURL }
        set { current.serverURL = newValue }
    }
    var clientID: String {
        get { current.clientID }
        set { current.clientID = newValue }
    }
    var clientSecret: String {
        get { current.clientSecret }
        set { current.clientSecret = newValue }
    }
    var mpdHost: String {
        get { current.mpdHost }
        set { current.mpdHost = newValue }
    }
    var mpdPort: String {
        get { current.mpdPort }
        set { current.mpdPort = newValue }
    }
    var mpdPassword: String {
        get { current.mpdPassword }
        set { current.mpdPassword = newValue }
    }
    var playlist: String {
        get { current.playlist }
        set { current.playlist = newValue }
    }

    func load(from config: AppConfig?) {
        scrollVolume = config?.scrollVolumeEnabled ?? false
        mediaKeys = config?.mediaKeysEnabled ?? false
        hotkey = config?.parsedHotKey?.canonical ?? (config?.hotkey ?? "")

        if let list = config?.profiles, !list.isEmpty {
            usesMultiProfile = true
            profiles = list.map(ProfileDraft.init(from:))
            if let active = config?.activeProfile,
               let idx = list.firstIndex(where: { $0.name.caseInsensitiveCompare(active) == .orderedSame }) {
                selectedIndex = idx
            } else {
                selectedIndex = 0
            }
        } else if let cfg = config, let single = try? cfg.currentProfile() {
            usesMultiProfile = false
            var p = ProfileDraft(from: single)
            p.name = "Server 1"
            profiles = [p]
            selectedIndex = 0
        } else {
            usesMultiProfile = false
            profiles = [ProfileDraft(name: "Server 1")]
            selectedIndex = 0
        }
    }

    func addProfile() {
        if !usesMultiProfile {
            usesMultiProfile = true
            if profiles[0].name == "Default" || profiles[0].name.trimmingCharacters(in: .whitespaces).isEmpty {
                profiles[0].name = "Server 1"
            }
        }
        var nextNum = profiles.count + 1
        while profiles.contains(where: { $0.name.caseInsensitiveCompare("Server \(nextNum)") == .orderedSame }) {
            nextNum += 1
        }
        var added = ProfileDraft(name: "Server \(nextNum)")
        added.mode = .mpd
        profiles.append(added)
        selectedIndex = profiles.count - 1
    }

    func removeSelectedProfile() {
        guard profiles.count > 1, profiles.indices.contains(selectedIndex) else { return }
        profiles.remove(at: selectedIndex)
        selectedIndex = min(selectedIndex, profiles.count - 1)
        if profiles.count == 1 {
            usesMultiProfile = false
        }
    }

    /// Builds a single-profile `AppConfig` for testing or browsing playlists on the currently
    /// edited profile alone, even if other profiles in the draft are not filled in yet.
    func makeSelectedProfileConfig(requirePlaylist: Bool = true) throws -> AppConfig {
        let p = try current.toProfile(requirePlaylist: requirePlaylist)
        let cfg = AppConfig(backend: p.backend, playlist: p.playlist, mopidy: p.mopidy, mpd: p.mpd,
                            scrollVolume: scrollVolume, mediaKeys: mediaKeys, hotkey: hotkey)
        try cfg.validate(requirePlaylist: requirePlaylist)
        return cfg
    }

    func makeConfig(requirePlaylist: Bool = true) throws -> AppConfig {
        let config: AppConfig
        if usesMultiProfile || profiles.count > 1 {
            var built: [AppConfig.Profile] = []
            for item in profiles {
                built.append(try item.toProfile(requirePlaylist: requirePlaylist))
            }
            let active = built.indices.contains(selectedIndex) ? built[selectedIndex].name : built.first?.name
            config = AppConfig(activeProfile: active, profiles: built,
                               scrollVolume: scrollVolume, mediaKeys: mediaKeys, hotkey: hotkey)
        } else {
            let p = try current.toProfile(requirePlaylist: requirePlaylist)
            config = AppConfig(backend: p.backend, playlist: p.playlist, mopidy: p.mopidy, mpd: p.mpd,
                               scrollVolume: scrollVolume, mediaKeys: mediaKeys, hotkey: hotkey)
        }
        try config.validate(requirePlaylist: requirePlaylist)
        return config
    }
}

/// State of the in-panel playlist browser: the server's playlists, filtered, with a track count
/// for the selected one. Counts are fetched on demand only.
@MainActor
struct PlaylistBrowser {
    var items: [PlaylistRef] = []
    var filter = ""
    var loading = false
    var counting = false
    var count: Int?
    var error: String?
}
