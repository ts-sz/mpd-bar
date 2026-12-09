import Foundation

/// Mopidy over its HTTP JSON-RPC API (`/mopidy/rpc`), optionally behind
/// Cloudflare Access with a service token.
@MainActor
public final class MopidyBackend: PlayerBackend {
    private let endpoint: URL
    private let wsEndpoint: URL?
    private let headers: [String: String]
    private let wsHeaders: [String: String]
    private let playlist: String
    private let urlSession: URLSession
    private var playlistURI: String?
    nonisolated(unsafe) private var wsTask: URLSessionWebSocketTask?
    nonisolated(unsafe) private var wsReader: Task<Void, Never>?
    private var wsWaiter: (id: Int, cont: CheckedContinuation<Void, Error>)?
    private var wsWaiterSeq = 0
    private var wsHasQueuedEvent = false
    private var wsDisabledUntil = Date.distantPast

    public init(baseURL: String, playlist: String, cfClientID: String?, cfClientSecret: String?,
                session: URLSession? = nil) throws {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.hasSuffix("/mopidy/rpc") { s += "/mopidy/rpc" }
        guard let url = URL(string: s), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host != nil else {
            throw PlayerError.invalidURL(baseURL)
        }
        endpoint = url

        var wsComps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        wsComps?.scheme = (scheme == "https") ? "wss" : "ws"
        if var path = wsComps?.path, path.hasSuffix("/mopidy/rpc") {
            path.removeLast("/mopidy/rpc".count)
            wsComps?.path = path + "/mopidy/ws"
        }
        wsEndpoint = wsComps?.url

        var h = ["Content-Type": "application/json", "User-Agent": "mpd-bar/\(Version.string)"]
        var wsh = ["User-Agent": "mpd-bar/\(Version.string)"]
        if let id = cfClientID, let secret = cfClientSecret {
            h["CF-Access-Client-Id"] = id
            h["CF-Access-Client-Secret"] = secret
            wsh["CF-Access-Client-Id"] = id
            wsh["CF-Access-Client-Secret"] = secret
        }
        headers = h
        wsHeaders = wsh
        self.playlist = playlist
        self.urlSession = session ?? Self.defaultSession
    }

    deinit {
        wsReader?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
    }

    /// Own session: no cache, no waiting for connectivity, and a hard cap per request, so a
    /// half-open connection after sleep fails in seconds instead of holding the queue.
    private static let defaultSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        c.waitsForConnectivity = false
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c)
    }()

    // MARK: JSON-RPC

    /// Runs several calls in one HTTP request (JSON-RPC 2.0 batch); results in call order.
    func batch(_ calls: [(String, [String: Any])]) async throws -> [Any?] {
        let payload: [[String: Any]] = calls.enumerated().map { i, c in
            ["jsonrpc": "2.0", "id": i + 1, "method": c.0, "params": c.1]
        }
        var req = URLRequest(url: endpoint, timeoutInterval: 8)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await urlSession.data(for: req)
        } catch {
            throw PlayerError.unreachable(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else { throw PlayerError.unreachable("no HTTP response") }
        // Cloudflare Access answers an unauthenticated request with a redirect to its login page.
        if http.url?.host != endpoint.host || [401, 403].contains(http.statusCode) {
            throw PlayerError.accessDenied
        }
        guard http.statusCode == 200 else { throw PlayerError.http(http.statusCode) }
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw PlayerError.protocolError("Unexpected answer: is this a Mopidy server?")
        }
        var byID: [Int: Any] = [:]
        for item in items {
            guard let id = item["id"] as? Int else { continue }
            if let err = item["error"] as? [String: Any] {
                throw PlayerError.protocolError("Mopidy: \(err["message"] as? String ?? "error")")
            }
            if let r = item["result"], !(r is NSNull) { byID[id] = r }
        }
        return (1...calls.count).map { byID[$0] }
    }

    func call(_ method: String, _ params: [String: Any] = [:]) async throws -> Any? {
        try await batch([(method, params)]).first ?? nil
    }

    // MARK: PlayerBackend

    public func status() async throws -> PlayerStatus {
        let r = try await batch([
            ("core.playback.get_state", [:]),
            ("core.playback.get_current_track", [:]),
            ("core.playback.get_stream_title", [:]),
            ("core.mixer.get_volume", [:]),
            ("core.mixer.get_mute", [:]),
        ])
        let track = r[1] as? [String: Any]
        return PlayerStatus(
            state: PlaybackState(rawValue: (r[0] as? String) ?? "stopped") ?? .stopped,
            volume: r[3] as? Int,
            currentURI: track?["uri"] as? String,
            currentName: track?["name"] as? String,
            streamTitle: r[2] as? String,
            muted: r.count > 4 ? r[4] as? Bool : nil)
    }

    private func resolvePlaylistURI() async throws -> String {
        if let uri = playlistURI { return uri }
        if playlist.contains(":") {           // already a URI, e.g. m3u:radios.m3u8
            playlistURI = playlist
            return playlist
        }
        let all = (try await call("core.playlists.as_list") as? [[String: Any]]) ?? []
        let names = all.compactMap { $0["name"] as? String }
        guard let match = all.first(where: {
            ($0["name"] as? String)?.caseInsensitiveCompare(playlist) == .orderedSame
        }), let uri = match["uri"] as? String else {
            throw PlayerError.playlistNotFound(playlist, available: names)
        }
        playlistURI = uri
        return uri
    }

    public func playlists() async throws -> [PlaylistRef] {
        let all = (try await call("core.playlists.as_list") as? [[String: Any]]) ?? []
        return all.compactMap { p in
            guard let uri = p["uri"] as? String else { return nil }
            return PlaylistRef(name: (p["name"] as? String) ?? uri, uri: uri)
        }
    }

    public func stations() async throws -> [Station] {
        let uri = try await resolvePlaylistURI()
        let pl = try await call("core.playlists.lookup", ["uri": uri]) as? [String: Any]
        guard let pl else { throw PlayerError.playlistNotFound(playlist, available: []) }
        let tracks = pl["tracks"] as? [[String: Any]] ?? []
        return tracks.compactMap { t in
            guard let u = t["uri"] as? String else { return nil }
            let name = (t["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Station.fallbackName(for: u)
            return Station(name: name, uri: u)
        }
    }

    public func play(_ station: Station) async throws {
        _ = try await batch([
            ("core.playback.stop", [:]),
            ("core.tracklist.clear", [:]),
            ("core.tracklist.add", ["uris": [station.uri]]),
            ("core.playback.play", [:]),
        ])
    }

    public func pause() async throws { _ = try await call("core.playback.pause") }
    public func resume() async throws { _ = try await call("core.playback.resume") }
    public func stop() async throws { _ = try await call("core.playback.stop") }

    public func setVolume(_ volume: Int) async throws {
        _ = try await call("core.mixer.set_volume", ["volume": max(0, min(100, volume))])
    }

    public func setMute(_ muted: Bool) async throws {
        _ = try await call("core.mixer.set_mute", ["mute": muted])
    }

    // MARK: Real-time WebSocket events (/mopidy/ws)

    private static let relevantEvents: Set<String> = [
        "playback_state_changed",
        "track_playback_started",
        "track_playback_paused",
        "track_playback_resumed",
        "track_playback_ended",
        "stream_title_changed",
        "volume_changed",
        "mute_changed",
        "playlist_changed",
        "playlists_loaded",
        "tracklist_changed",
    ]

    package static func isRelevantWebSocketMessage(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else {
            return false
        }
        return relevantEvents.contains(event)
    }

    private func ensureWebSocket() throws -> URLSessionWebSocketTask {
        if let existing = wsTask, existing.state == .running, wsReader != nil {
            return existing
        }
        closeWebSocket()
        guard Date() >= wsDisabledUntil else {
            throw PlayerError.unreachable("WebSocket temporarily disabled")
        }
        guard let wsURL = wsEndpoint else {
            throw PlayerError.invalidURL(endpoint.absoluteString)
        }
        var req = URLRequest(url: wsURL, timeoutInterval: 10)
        for (k, v) in wsHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let task = urlSession.webSocketTask(with: req)
        task.resume()
        wsTask = task

        wsReader = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    guard let self, self.wsTask === task else { return }
                    let text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(decoding: d, as: UTF8.self)
                    @unknown default: text = nil
                    }
                    if let text, Self.isRelevantWebSocketMessage(text) {
                        if let waiter = self.wsWaiter {
                            self.wsWaiter = nil
                            waiter.cont.resume()
                        } else {
                            self.wsHasQueuedEvent = true
                        }
                    }
                } catch {
                    guard let self, self.wsTask === task else { return }
                    self.closeWebSocket(backoffSeconds: 60,
                                        failWaiterWith: PlayerError.unreachable(error.localizedDescription))
                    return
                }
            }
        }
        return task
    }

    private func closeWebSocket(backoffSeconds: TimeInterval = 0, failWaiterWith err: Error? = nil) {
        wsReader?.cancel()
        wsReader = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsHasQueuedEvent = false
        if backoffSeconds > 0 {
            wsDisabledUntil = Date().addingTimeInterval(backoffSeconds)
        }
        if let waiter = wsWaiter {
            wsWaiter = nil
            waiter.cont.resume(throwing: err ?? CancellationError())
        }
    }

    private static func sendPing(_ task: URLSessionWebSocketTask) async throws {
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            task.sendPing { err in
                guard once.claim() else { return }
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            }
        }
    }

    /// Listens on `/mopidy/ws` for a playback/mixer/playlist event up to `maxSeconds` without
    /// tearing down the persistent WebSocket on heartbeat timeouts. Falls back to HTTP polling
    /// automatically if a proxy blocks WebSocket upgrades.
    public func waitForChange(maxSeconds: UInt64) async throws {
        let task = try ensureWebSocket()
        if wsHasQueuedEvent {
            wsHasQueuedEvent = false
            return
        }

        wsWaiterSeq += 1
        let myID = wsWaiterSeq
        let timedOut = OnceFlag()
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: maxSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if let waiter = self.wsWaiter, waiter.id == myID, timedOut.claim() {
                self.wsWaiter = nil
                waiter.cont.resume()
            }
        }
        defer { timer.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if let previous = self.wsWaiter {
                    self.wsWaiter = nil
                    previous.cont.resume()
                }
                self.wsWaiter = (id: myID, cont: cont)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let waiter = self.wsWaiter, waiter.id == myID else { return }
                self.wsWaiter = nil
                waiter.cont.resume(throwing: CancellationError())
            }
        }

        // If the heartbeat timer woke us (no WS frame arrived during maxSeconds), verify socket liveness.
        if !timedOut.claim() {
            do {
                try await withDeadline(seconds: 5) { try await Self.sendPing(task) }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                closeWebSocket(backoffSeconds: 30)
                throw PlayerError.unreachable(error.localizedDescription)
            }
        }
    }
}
