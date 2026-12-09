import Foundation

/// Contents of `~/.config/mpd-bar/config.json`.
///
/// Supports both the flat single-server shape:
/// ```json
/// {
///   "backend": "mopidy",
///   "playlist": "radios",
///   "mopidy": {
///     "url": "https://music.example.com",
///     "cloudflare_access": { "client_id": "...", "client_secret": "..." }
///   }
/// }
/// ```
/// and named multi-server profiles + optional desktop integrations:
/// ```json
/// {
///   "active_profile": "Office",
///   "profiles": [
///     { "name": "Office", "backend": "mopidy", "playlist": "radios", "mopidy": { "url": "..." } },
///     { "name": "Home", "backend": "mpd", "playlist": "radios", "mpd": { "host": "music.local", "port": 6600 } }
///   ],
///   "scroll_volume": true,
///   "media_keys": false,
///   "hotkey": "opt+cmd+m"
/// }
/// ```
public struct AppConfig: Codable, Equatable, Sendable {
    public enum Backend: String, Codable, Sendable {
        case mopidy, mpd
    }

    public struct CloudflareAccess: Codable, Equatable, Sendable {
        public var clientId: String
        public var clientSecret: String

        public init(clientId: String, clientSecret: String) {
            self.clientId = clientId
            self.clientSecret = clientSecret
        }
    }

    public struct Mopidy: Codable, Equatable, Sendable {
        public var url: String
        public var cloudflareAccess: CloudflareAccess?

        public init(url: String, cloudflareAccess: CloudflareAccess? = nil) {
            self.url = url
            self.cloudflareAccess = cloudflareAccess
        }
    }

    public struct MPD: Codable, Equatable, Sendable {
        public var host: String
        public var port: Int?
        public var password: String?

        public init(host: String, port: Int? = nil, password: String? = nil) {
            self.host = host
            self.port = port
            self.password = password
        }
    }

    public struct Profile: Codable, Equatable, Sendable, Identifiable {
        public var name: String
        public var backend: Backend
        public var playlist: String
        public var mopidy: Mopidy?
        public var mpd: MPD?

        public var id: String { name }

        public init(name: String, backend: Backend, playlist: String, mopidy: Mopidy? = nil, mpd: MPD? = nil) {
            self.name = name
            self.backend = backend
            self.playlist = playlist
            self.mopidy = mopidy
            self.mpd = mpd
        }

        public func validate(requirePlaylist: Bool = true, prefix: String = "") throws {
            let pfx = prefix.isEmpty ? "" : "\(prefix)."
            if requirePlaylist && AppConfig.blank(playlist) {
                throw ConfigError.invalid("\"\(pfx)playlist\" is empty. List the server's playlists with: mpdbar-probe playlists")
            }
            switch backend {
            case .mopidy:
                guard let m = mopidy else {
                    throw ConfigError.invalid("\"\(pfx)backend\" is \"mopidy\" but there is no \"\(pfx)mopidy\" section.")
                }
                if AppConfig.blank(m.url) { throw ConfigError.invalid("\"\(pfx)mopidy.url\" is empty.") }
                if let cf = m.cloudflareAccess {
                    if AppConfig.blank(cf.clientId) { throw ConfigError.invalid("\"\(pfx)mopidy.cloudflare_access.client_id\" is empty.") }
                    if AppConfig.blank(cf.clientSecret) { throw ConfigError.invalid("\"\(pfx)mopidy.cloudflare_access.client_secret\" is empty.") }
                }
            case .mpd:
                guard let d = mpd else {
                    throw ConfigError.invalid("\"\(pfx)backend\" is \"mpd\" but there is no \"\(pfx)mpd\" section.")
                }
                if AppConfig.blank(d.host) { throw ConfigError.invalid("\"\(pfx)mpd.host\" is empty.") }
                if let p = d.port, !(1...65535).contains(p) { throw ConfigError.invalid("\"\(pfx)mpd.port\" must be 1-65535.") }
            }
        }

        public var summary: String {
            switch backend {
            case .mopidy:
                let url = mopidy?.url ?? "?"
                let auth = mopidy?.cloudflareAccess == nil ? "direct" : "Cloudflare Access"
                return "Mopidy \(url) (\(auth)), playlist \"\(playlist)\""
            case .mpd:
                let host = mpd?.host ?? "?"
                let port = mpd?.port ?? 6600
                let pw = (mpd?.password ?? "").isEmpty ? "" : ", password set"
                return "MPD \(host):\(port)\(pw), playlist \"\(playlist)\""
            }
        }
    }

    // Flat single-server fields (omitted when `profiles` is used).
    public var backend: Backend?
    public var playlist: String?
    public var mopidy: Mopidy?
    public var mpd: MPD?

    // Multi-server profile fields (optional).
    public var activeProfile: String?
    public var profiles: [Profile]?

    // Opt-in desktop features (omitted when false / empty to keep config.json minimal).
    public var scrollVolume: Bool?
    public var mediaKeys: Bool?
    public var hotkey: String?

    public init(backend: Backend, playlist: String, mopidy: Mopidy? = nil, mpd: MPD? = nil,
                scrollVolume: Bool? = nil, mediaKeys: Bool? = nil, hotkey: String? = nil) {
        self.backend = backend
        self.playlist = playlist
        self.mopidy = mopidy
        self.mpd = mpd
        self.scrollVolume = scrollVolume == true ? true : nil
        self.mediaKeys = mediaKeys == true ? true : nil
        let hk = hotkey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.hotkey = hk.isEmpty ? nil : hk
    }

    public init(activeProfile: String?, profiles: [Profile],
                scrollVolume: Bool? = nil, mediaKeys: Bool? = nil, hotkey: String? = nil) {
        self.activeProfile = activeProfile
        self.profiles = profiles
        self.scrollVolume = scrollVolume == true ? true : nil
        self.mediaKeys = mediaKeys == true ? true : nil
        let hk = hotkey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.hotkey = hk.isEmpty ? nil : hk
    }

    /// Placeholder written by `mpdbar-probe init` and the app's "Create config file" button.
    public static let template = AppConfig(
        backend: .mopidy,
        playlist: "",
        mopidy: Mopidy(url: "http://music.local:6680"),
        mpd: MPD(host: "music.local", port: 6600, password: ""))

    fileprivate static func blank(_ s: String?) -> Bool {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// All configured profiles (returns a 1-element array `"Default"` when using the flat format).
    public var allProfiles: [Profile] {
        if let list = profiles, !list.isEmpty { return list }
        return [Profile(name: "Default", backend: backend ?? .mopidy, playlist: playlist ?? "",
                        mopidy: mopidy, mpd: mpd)]
    }

    public var hasMultipleProfiles: Bool {
        (profiles?.count ?? 0) > 1
    }

    /// Currently selected profile.
    public func currentProfile() throws -> Profile {
        if let list = profiles, !list.isEmpty {
            if let wanted = activeProfile?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty {
                if let match = list.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) {
                    return match
                }
                let available = list.map(\.name).joined(separator: ", ")
                throw ConfigError.invalid("profile \"\(wanted)\" not found. Available: \(available)")
            }
            return list[0]
        }
        guard let b = backend else {
            throw ConfigError.invalid("missing key \"backend\".")
        }
        guard let pl = playlist else {
            throw ConfigError.invalid("missing key \"playlist\".")
        }
        return Profile(name: "Default", backend: b, playlist: pl, mopidy: mopidy, mpd: mpd)
    }

    public var effectivePlaylist: String {
        (try? currentProfile().playlist) ?? playlist ?? ""
    }

    public var scrollVolumeEnabled: Bool { scrollVolume == true }
    public var mediaKeysEnabled: Bool { mediaKeys == true }

    public var parsedHotKey: HotKeySpec? {
        guard let hk = hotkey?.trimmingCharacters(in: .whitespacesAndNewlines), !hk.isEmpty else { return nil }
        return try? HotKeySpec.parse(hk)
    }

    /// Returns a copy with the active profile's playlist updated (preserving flat vs multi-profile shape).
    public mutating func setActivePlaylist(_ newPlaylist: String) throws {
        if var list = profiles, !list.isEmpty {
            let active = try currentProfile()
            if let idx = list.firstIndex(where: { $0.name.caseInsensitiveCompare(active.name) == .orderedSame }) {
                list[idx].playlist = newPlaylist
                profiles = list
            }
        } else {
            playlist = newPlaylist
        }
    }

    /// Switches `active_profile` to `wanted` (case-insensitive) and updates it to canonical case.
    public mutating func selectProfile(_ wanted: String) throws {
        guard let list = profiles, !list.isEmpty else {
            throw ConfigError.invalid("No profiles configured in config.json.")
        }
        guard let match = list.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
            let available = list.map(\.name).joined(separator: ", ")
            throw ConfigError.invalid("profile \"\(wanted)\" not found. Available: \(available)")
        }
        activeProfile = match.name
    }

    /// Semantic checks the JSON decoder cannot make. Throws `ConfigError.invalid`.
    /// `requirePlaylist: false` accepts an empty playlist, to list the server's playlists first.
    public func validate(requirePlaylist: Bool = true) throws {
        if let hk = hotkey?.trimmingCharacters(in: .whitespacesAndNewlines), !hk.isEmpty {
            _ = try HotKeySpec.parse(hk)
        }
        if let list = profiles {
            guard !list.isEmpty else {
                throw ConfigError.invalid("\"profiles\" cannot be empty.")
            }
            var seen = Set<String>()
            for (idx, p) in list.enumerated() {
                let trimmed = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    throw ConfigError.invalid("\"profiles[\(idx)].name\" is empty.")
                }
                if !seen.insert(trimmed.lowercased()).inserted {
                    throw ConfigError.invalid("duplicate profile name \"\(trimmed)\".")
                }
                let isSelected: Bool
                if let wanted = activeProfile?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty {
                    isSelected = trimmed.caseInsensitiveCompare(wanted) == .orderedSame
                } else {
                    isSelected = idx == 0
                }
                try p.validate(requirePlaylist: requirePlaylist && isSelected, prefix: "profiles[\(idx)]")
            }
            _ = try currentProfile()
        } else {
            let current = try currentProfile()
            try current.validate(requirePlaylist: requirePlaylist)
        }
    }

    @MainActor
    public func makeBackend(requirePlaylist: Bool = true) throws -> PlayerBackend {
        try validate(requirePlaylist: requirePlaylist)
        let active = try currentProfile()
        let name = active.playlist.trimmingCharacters(in: .whitespacesAndNewlines)
        switch active.backend {
        case .mopidy:
            let m = active.mopidy!
            let cf = m.cloudflareAccess
            return try MopidyBackend(
                baseURL: m.url, playlist: name,
                cfClientID: cf?.clientId.trimmingCharacters(in: .whitespacesAndNewlines),
                cfClientSecret: cf?.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        case .mpd:
            let d = active.mpd!
            let pw = (d.password ?? "").isEmpty ? nil : d.password
            return MPDBackend(host: d.host.trimmingCharacters(in: .whitespacesAndNewlines),
                              port: d.port ?? 6600, password: pw, playlist: name)
        }
    }

    /// One-line description with every secret masked, for the panel and the probe.
    public var summary: String {
        guard let active = try? currentProfile() else { return "Invalid configuration" }
        if let list = profiles, list.count > 1 {
            return "[\(active.name)] \(active.summary)"
        }
        return active.summary
    }
}

public enum ConfigError: LocalizedError, Sendable {
    case missing(String)
    case unreadable(String, String)
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let path):
            return "No config file at \(path)."
        case .unreadable(let path, let why):
            return "Cannot read \(path): \(why)"
        case .invalid(let why):
            return "Config error: \(why)"
        }
    }
}

public enum ConfigFile {
    /// `$MPDBAR_CONFIG`, else `$XDG_CONFIG_HOME/mpd-bar/config.json`, else `~/.config/mpd-bar/config.json`.
    public static var defaultURL: URL {
        let env = ProcessInfo.processInfo.environment
        if let p = env["MPDBAR_CONFIG"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        let base: URL
        if let x = env["XDG_CONFIG_HOME"], !x.isEmpty {
            base = URL(fileURLWithPath: (x as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config", isDirectory: true)
        }
        return base.appendingPathComponent("mpd-bar", isDirectory: true).appendingPathComponent("config.json")
    }

    /// Path with the home directory shortened to `~`.
    public static func display(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }

    public static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Restricts the file to its owner (0600). Returns true when the mode had to change.
    @discardableResult
    public static func restrictPermissions(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard let mode = (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber else {
            return false
        }
        if mode.intValue & 0o077 == 0 { return false }
        return (try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)) != nil
    }

    public static func load(_ url: URL = defaultURL, requirePlaylist: Bool = true) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ConfigError.missing(display(url)) }
        restrictPermissions(url)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ConfigError.unreadable(display(url), error.localizedDescription)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let config: AppConfig
        do {
            config = try decoder.decode(AppConfig.self, from: data)
        } catch let e as DecodingError {
            throw ConfigError.invalid(describe(e))
        }
        try config.validate(requirePlaylist: requirePlaylist)
        return config
    }

    public static func encode(_ config: AppConfig) throws -> Data {
        var clean = config
        if clean.scrollVolume != true { clean.scrollVolume = nil }
        if clean.mediaKeys != true { clean.mediaKeys = nil }
        if let hk = clean.hotkey?.trimmingCharacters(in: .whitespacesAndNewlines), !hk.isEmpty {
            clean.hotkey = (try? HotKeySpec.parse(hk).canonical) ?? hk
        } else {
            clean.hotkey = nil
        }
        if let list = clean.profiles, !list.isEmpty {
            clean.backend = nil
            clean.playlist = nil
            clean.mopidy = nil
            clean.mpd = nil
        } else {
            clean.profiles = nil
            clean.activeProfile = nil
        }

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(clean) + Data("\n".utf8)
    }

    /// Writes atomically with mode 0600, creating the directory with mode 0700.
    public static func write(_ config: AppConfig, to url: URL = defaultURL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let createdDir = !fm.fileExists(atPath: dir.path)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if createdDir { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        let tmp = dir.appendingPathComponent(".config.json.\(ProcessInfo.processInfo.processIdentifier).tmp")
        guard fm.createFile(atPath: tmp.path, contents: try encode(config), attributes: [.posixPermissions: 0o600]) else {
            throw ConfigError.unreadable(display(tmp), "cannot write")
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
        restrictPermissions(url)
    }

    static func path(_ keys: [CodingKey]) -> String {
        let parts = keys.map { k -> String in
            if let i = k.intValue { return "[\(i)]" }
            return snake(k.stringValue)
        }
        return parts.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
    }

    static func snake(_ s: String) -> String {
        var out = ""
        for ch in s {
            if ch.isUppercase {
                out += "_" + ch.lowercased()
            } else {
                out.append(ch)
            }
        }
        return out
    }

    // `if case` rather than `switch`: DecodingError may gain cases, and both `default` and
    // `@unknown default` draw a warning on some toolchains (CI builds with warnings as errors).
    static func describe(_ e: DecodingError) -> String {
        if case .keyNotFound(let key, let ctx) = e {
            return "missing key \"\(path(ctx.codingPath + [key]))\"."
        }
        if case .typeMismatch(let type, let ctx) = e {
            return "\"\(path(ctx.codingPath))\" should be \(typeName(type))."
        }
        if case .valueNotFound(let type, let ctx) = e {
            return "\"\(path(ctx.codingPath))\" is null, expected \(typeName(type))."
        }
        if case .dataCorrupted(let ctx) = e {
            if ctx.codingPath.isEmpty {
                let detail = (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
                return "not valid JSON" + (detail.map { " (\($0))" } ?? "") + "."
            }
            if ctx.codingPath.last?.stringValue == "backend" {
                return "\"backend\" must be \"mopidy\" or \"mpd\"."
            }
            return "\"\(path(ctx.codingPath))\": \(ctx.debugDescription)"
        }
        return e.localizedDescription
    }

    static func typeName(_ t: Any.Type) -> String {
        switch t {
        case is String.Type: return "a string"
        case is Int.Type: return "a number"
        case is Bool.Type: return "a boolean"
        default: return "an object"
        }
    }
}
