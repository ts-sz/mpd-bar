import Foundation

public enum Version {
    public static let string = "0.7.0"
}

/// One entry of the station playlist.
public struct Station: Identifiable, Hashable, Sendable {
    public let name: String
    public let uri: String
    public var id: String { uri }

    public init(name: String, uri: String) {
        self.name = name
        self.uri = uri
    }

    /// Readable fallback when the server gives no title: the stream host.
    public static func fallbackName(for uri: String) -> String {
        if let host = URL(string: uri)?.host, !host.isEmpty { return host }
        return uri
    }
}

/// A stored playlist on the server. For MPD the URI is the name.
public struct PlaylistRef: Hashable, Sendable {
    public let name: String
    public let uri: String

    public init(name: String, uri: String) {
        self.name = name
        self.uri = uri
    }
}

public enum PlaybackState: String, Sendable {
    case playing, paused, stopped
}

public struct PlayerStatus: Sendable, Equatable {
    public var state: PlaybackState
    public var volume: Int?
    public var currentURI: String?
    public var currentName: String?
    public var streamTitle: String?
    /// nil when the server has no mute (MPD): the UI then hides the mute toggle.
    public var muted: Bool?

    public init(state: PlaybackState = .stopped, volume: Int? = nil, currentURI: String? = nil,
                currentName: String? = nil, streamTitle: String? = nil, muted: Bool? = nil) {
        self.muted = muted
        self.state = state
        self.volume = volume
        self.currentURI = currentURI
        self.currentName = currentName
        self.streamTitle = streamTitle
    }
}

public enum PlayerError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL(String)
    case accessDenied
    case http(Int)
    case unreachable(String)
    case protocolError(String)
    case playlistNotFound(String, available: [String])

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Not configured yet: create the config file from Settings."
        case .invalidURL(let s):
            return "Invalid server URL: \(s)"
        case .accessDenied:
            return "Access denied. Check the Cloudflare Access client ID and secret."
        case .http(let code):
            return "Server returned HTTP \(code)."
        case .unreachable(let why):
            return "Server unreachable (\(why))."
        case .protocolError(let why):
            return why
        case .playlistNotFound(let name, let available):
            let list = available.prefix(8).joined(separator: ", ")
            return available.isEmpty
                ? "Playlist \"\(name)\" not found."
                : "Playlist \"\(name)\" not found. Available: \(list)"
        }
    }
}

/// Parsed global keyboard shortcut such as `"opt+cmd+m"` or `"ctrl+shift+f8"`.
public struct HotKeySpec: Equatable, Sendable {
    public var command: Bool
    public var option: Bool
    public var control: Bool
    public var shift: Bool
    public var keyCode: UInt32
    public var canonical: String
    public var symbolDisplay: String

    private static let keyCodes: [String: (code: UInt32, label: String)] = [
        "a": (0, "A"), "s": (1, "S"), "d": (2, "D"), "f": (3, "F"), "h": (4, "H"),
        "g": (5, "G"), "z": (6, "Z"), "x": (7, "X"), "c": (8, "C"), "v": (9, "V"),
        "b": (11, "B"), "q": (12, "Q"), "w": (13, "W"), "e": (14, "E"), "r": (15, "R"),
        "y": (16, "Y"), "t": (17, "T"), "1": (18, "1"), "2": (19, "2"), "3": (20, "3"),
        "4": (21, "4"), "6": (22, "6"), "5": (23, "5"), "=": (24, "="), "9": (25, "9"),
        "7": (26, "7"), "-": (27, "-"), "8": (28, "8"), "0": (29, "0"), "]": (30, "]"),
        "o": (31, "O"), "u": (32, "U"), "[": (33, "["), "i": (34, "I"), "p": (35, "P"),
        "l": (37, "L"), "j": (38, "J"), "'": (39, "'"), "k": (40, "K"), ";": (41, ";"),
        "\\": (42, "\\"), ",": (43, ","), "/": (44, "/"), "n": (45, "N"), "m": (46, "M"),
        ".": (47, "."), "space": (49, "Space"), "`": (50, "`"),
        "f1": (122, "F1"), "f2": (120, "F2"), "f3": (99, "F3"), "f4": (118, "F4"),
        "f5": (96, "F5"), "f6": (97, "F6"), "f7": (98, "F7"), "f8": (100, "F8"),
        "f9": (101, "F9"), "f10": (109, "F10"), "f11": (103, "F11"), "f12": (111, "F12"),
    ]

    public static func parse(_ raw: String) throws -> HotKeySpec {
        let tokens = raw
            .lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard tokens.count >= 2 else {
            throw ConfigError.invalid("\"hotkey\" must combine at least one modifier (cmd, opt, ctrl) and a key, e.g. \"opt+cmd+m\".")
        }
        var cmd = false
        var opt = false
        var ctrl = false
        var shift = false
        var keyToken: String?

        for tok in tokens {
            switch tok {
            case "cmd", "command": cmd = true
            case "opt", "option", "alt": opt = true
            case "ctrl", "control": ctrl = true
            case "shift": shift = true
            default:
                if keyToken != nil {
                    throw ConfigError.invalid("\"hotkey\" cannot contain multiple keys (\"\(raw)\").")
                }
                keyToken = tok
            }
        }

        guard cmd || opt || ctrl else {
            throw ConfigError.invalid("\"hotkey\" must include cmd, opt, or ctrl.")
        }
        guard let k = keyToken, let entry = keyCodes[k] else {
            throw ConfigError.invalid("unsupported key in \"hotkey\": \"\(keyToken ?? raw)\".")
        }

        var parts: [String] = []
        var symbols = ""
        if ctrl { parts.append("ctrl"); symbols += "⌃" }
        if opt { parts.append("opt"); symbols += "⌥" }
        if shift { parts.append("shift"); symbols += "⇧" }
        if cmd { parts.append("cmd"); symbols += "⌘" }
        parts.append(k)
        symbols += entry.label

        return HotKeySpec(command: cmd, option: opt, control: ctrl, shift: shift,
                          keyCode: entry.code, canonical: parts.joined(separator: "+"),
                          symbolDisplay: symbols)
    }
}

/// What every server type provides to the UI.
@MainActor
public protocol PlayerBackend: AnyObject {
    func status() async throws -> PlayerStatus
    func stations() async throws -> [Station]
    func playlists() async throws -> [PlaylistRef]
    func play(_ station: Station) async throws
    func pause() async throws
    func resume() async throws
    func stop() async throws
    func setVolume(_ volume: Int) async throws
    func setMute(_ muted: Bool) async throws
    /// Suspends until the server signals a playback, mixer, or playlist change (MPD `idle` or
    /// Mopidy WebSocket), or until `maxSeconds` elapses. Throws if push events are unavailable so
    /// the caller falls back to timed polling.
    func waitForChange(maxSeconds: UInt64) async throws
}
