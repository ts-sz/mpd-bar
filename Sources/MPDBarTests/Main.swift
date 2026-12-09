import AppKit
import Darwin
import Foundation
import MPDBarCore

/// Protocol, config, and icon verification suite built as a standalone executable target so it
/// runs with the Xcode Command Line Tools alone (which do not ship `XCTest.framework`) as well
/// as full Xcode toolchains in CI, under both Swift 5 and Swift 6 language modes.
private final class StubBox: @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private let lock = NSLock()
    private var fn: Handler?
    private var recordedHeaders: [String: String] = [:]

    func set(_ handler: @escaping Handler) {
        lock.lock()
        fn = handler
        recordedHeaders = [:]
        lock.unlock()
    }

    func record(headers: [String: String]) {
        lock.lock()
        recordedHeaders = headers
        lock.unlock()
    }

    func lastHeaders() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedHeaders
    }

    func get() -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return fn
    }
}

private final class StubURLProtocol: URLProtocol {
    static let box = StubBox()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.box.get() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@main
struct MPDBarTests {
    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String,
                              file: String = #fileID, line: Int = #line) rethrows {
        if !(try condition()) {
            fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
            exit(1)
        }
    }

    private static func makeStubSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }

    @MainActor
    static func main() async throws {
        try await testMopidyOutOfOrderBatchAndHeaders()
        try await testMopidyCloudflareRedirectMapsToAccessDenied()
        testMopidyWebSocketEventFiltering()
        testMPDFramingAndLossyUTF8()
        testMPDQuotingPreventsCommandInjection()
        try await testMPDIdlePushWakeup()
        try testConfigPermissionsAndMissingKeyDiagnostics()
        try testMultiServerProfilesAndFlatBackwardsCompatibility()
        try testHotKeyParsingAndValidation()
        testIconsProvideMultiScaleRepresentationsAndDistinctBitmaps()
        print("OK (10 test suites passed)")
    }

    @MainActor
    private static func testMopidyOutOfOrderBatchAndHeaders() async throws {
        StubURLProtocol.box.set { req in
            StubURLProtocol.box.record(headers: req.allHTTPHeaderFields ?? [:])
            let raw = bodyData(of: req)
            let calls = (try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]]) ?? []
            check(calls.count == 5, "expected 5 batched JSON-RPC calls, got \(calls.count)")
            let reply: [[String: Any]] = [
                ["jsonrpc": "2.0", "id": 5, "result": true],
                ["jsonrpc": "2.0", "id": 4, "result": 42],
                ["jsonrpc": "2.0", "id": 3, "result": "Miles Davis - So What"],
                ["jsonrpc": "2.0", "id": 2, "result": ["uri": "https://stream.example.com/fip", "name": "FIP"]],
                ["jsonrpc": "2.0", "id": 1, "result": "playing"],
            ]
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, try JSONSerialization.data(withJSONObject: reply))
        }

        let backend = try MopidyBackend(
            baseURL: "https://music.example.com/",
            playlist: "radios",
            cfClientID: "token-id",
            cfClientSecret: "token-secret",
            session: makeStubSession()
        )
        let st = try await backend.status()
        check(st.state == .playing, "expected playing state")
        check(st.volume == 42, "expected volume 42")
        check(st.muted == true, "expected muted true")
        check(st.currentName == "FIP", "expected station name FIP")
        check(st.streamTitle == "Miles Davis - So What", "expected stream title")
        let seenHeaders = StubURLProtocol.box.lastHeaders()
        check(seenHeaders["CF-Access-Client-Id"] == "token-id", "missing CF-Access-Client-Id header")
        check(seenHeaders["CF-Access-Client-Secret"] == "token-secret", "missing CF-Access-Client-Secret header")
    }

    @MainActor
    private static func testMopidyCloudflareRedirectMapsToAccessDenied() async throws {
        StubURLProtocol.box.set { _ in
            let loginURL = URL(string: "https://team.cloudflareaccess.com/cdn-cgi/access/login")!
            let resp = HTTPURLResponse(url: loginURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, Data("<html>login</html>".utf8))
        }

        let backend = try MopidyBackend(
            baseURL: "https://music.example.com",
            playlist: "radios",
            cfClientID: nil,
            cfClientSecret: nil,
            session: makeStubSession()
        )
        var denied = false
        do {
            _ = try await backend.status()
        } catch PlayerError.accessDenied {
            denied = true
        }
        check(denied, "expected Cloudflare Access redirect to throw PlayerError.accessDenied")
    }

    @MainActor
    private static func testMopidyWebSocketEventFiltering() {
        check(MopidyBackend.isRelevantWebSocketMessage("{\"event\":\"stream_title_changed\",\"title\":\"FIP\"}"),
              "stream_title_changed must trigger wakeup")
        check(MopidyBackend.isRelevantWebSocketMessage("{\"event\":\"volume_changed\",\"volume\":25}"),
              "volume_changed must trigger wakeup")
        check(!MopidyBackend.isRelevantWebSocketMessage("{\"event\":\"seeked\",\"time_position\":10}"),
              "seeked must not trigger redundant status polls")
        check(!MopidyBackend.isRelevantWebSocketMessage("not-json"),
              "malformed frames must be ignored safely")
    }

    private static func testMPDFramingAndLossyUTF8() {
        var partial = Data("file: http://radio.example/live\nTitle: Caf".utf8)
        check(!MPDConnection.isComplete(partial), "partial MPD frame must not report complete")

        partial.append(contentsOf: [0xE9])
        partial.append(Data(" Radio\nOK\n".utf8))
        check(MPDConnection.isComplete(partial), "terminated MPD frame must report complete")

        let lines = MPDConnection.lines(partial)
        check(lines.count == 3 && lines.last == "OK", "expected 3 decoded MPD lines ending in OK")
        check(lines[1].hasPrefix("Title: Caf"), "expected lossy UTF-8 decoding to preserve prefix")
    }

    private static func testMPDQuotingPreventsCommandInjection() {
        let escaped = MPDClient.quote("jazz\"\\playlist")
        check(escaped == "\"jazz\\\"\\\\playlist\"", "unexpected MPD quoting: \(escaped)")
    }

    private static func testMPDIdlePushWakeup() async throws {
        // Ephemeral local TCP socket simulating an MPD server answering `idle`.
        let listenFD = socket(AF_INET, SOCK_STREAM, 0)
        check(listenFD >= 0, "cannot create loopback socket")
        defer { close(listenFD) }

        var yes: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        check(bindRes == 0 && listen(listenFD, 2) == 0, "bind/listen failed")

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listenFD, $0, &len)
            }
        }
        check(nameRes == 0, "getsockname failed")
        let port = Int(UInt16(bigEndian: addr.sin_port))

        DispatchQueue.global().async {
            let clientFD = accept(listenFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { close(clientFD) }
            let greeting = "OK MPD 0.23.5\n"
            _ = greeting.withCString { send(clientFD, $0, strlen($0), 0) }
            var buf = [UInt8](repeating: 0, count: 256)
            let n = recv(clientFD, &buf, buf.count, 0)
            if n > 0, String(decoding: buf[..<n], as: UTF8.self).contains("idle ") {
                usleep(40_000)
                let changed = "changed: mixer\nOK\n"
                _ = changed.withCString { send(clientFD, $0, strlen($0), 0) }
            }
        }

        let client = MPDClient(host: "127.0.0.1", port: port, password: nil)
        let subsystems = try await client.waitForIdle(maxSeconds: 5)
        check(subsystems == ["mixer"], "expected MPD idle push to report [\"mixer\"], got \(subsystems)")
    }

    private static func testConfigPermissionsAndMissingKeyDiagnostics() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mpdbar-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("cfg/config.json")

        let secret = "super-secret-value-not-for-logs"
        let cfg = AppConfig(
            backend: .mopidy,
            playlist: "radios",
            mopidy: .init(url: "https://music.example.com",
                          cloudflareAccess: .init(clientId: "client-id", clientSecret: secret))
        )
        try ConfigFile.write(cfg, to: file)
        check(!cfg.summary.contains(secret), "AppConfig.summary must never expose secrets")

        // Verify flat single-server JSON omits multi-profile and opt-in keys for clean backwards compatibility.
        let rawText = try String(contentsOf: file, encoding: .utf8)
        check(!rawText.contains("profiles"), "flat config must not write empty profiles key")
        check(!rawText.contains("scroll_volume"), "disabled opt-in flags must stay omitted")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let loaded = try ConfigFile.load(file)
        check(loaded == cfg, "round-trip AppConfig mismatch")
        let mode = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
        check(((mode ?? 0) & 0o777) == 0o600, "ConfigFile.load must tighten permissions back to 0600")

        try Data("{\"backend\":\"mopidy\",\"playlist\":\"r\",\"mopidy\":{\"url\":\"https://music.example.com\",\"cloudflare_access\":{\"client_id\":\"x\"}}}".utf8)
            .write(to: file)
        var diagnostic = ""
        do {
            _ = try ConfigFile.load(file)
        } catch {
            diagnostic = error.localizedDescription
        }
        check(diagnostic.contains("mopidy.cloudflare_access.client_secret"),
              "expected exact missing key path, got: \(diagnostic)")
    }

    private static func testMultiServerProfilesAndFlatBackwardsCompatibility() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mpdbar-profiles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config.json")

        let office = AppConfig.Profile(
            name: "Office",
            backend: .mopidy,
            playlist: "radios-office",
            mopidy: .init(url: "https://music.example.com")
        )
        let home = AppConfig.Profile(
            name: "Home",
            backend: .mpd,
            playlist: "radios-home",
            mpd: .init(host: "music.local", port: 6600)
        )
        var cfg = AppConfig(activeProfile: "Office", profiles: [office, home],
                            scrollVolume: true, mediaKeys: false, hotkey: "Cmd+Opt+M")
        try ConfigFile.write(cfg, to: file)

        var loaded = try ConfigFile.load(file)
        check(loaded.hasMultipleProfiles, "expected multiple profiles")
        try check(loaded.currentProfile().name == "Office", "expected Office active")
        check(loaded.effectivePlaylist == "radios-office", "unexpected playlist")
        check(loaded.scrollVolumeEnabled && !loaded.mediaKeysEnabled, "unexpected opt-in flags")
        check(loaded.hotkey == "opt+cmd+m", "expected canonical hotkey")

        try loaded.selectProfile("home")
        try check(loaded.currentProfile().name == "Home", "case-insensitive profile switch failed")
        try loaded.setActivePlaylist("jazz-night")
        check(loaded.effectivePlaylist == "jazz-night", "setActivePlaylist must update active profile")
        check(loaded.allProfiles[0].playlist == "radios-office", "non-active profile must stay untouched")

        // Duplicate profile names must be rejected.
        cfg.profiles = [office, AppConfig.Profile(name: "office", backend: .mpd, playlist: "r", mpd: .init(host: "music.local"))]
        var dupRejected = false
        do {
            try cfg.validate()
        } catch {
            dupRejected = error.localizedDescription.contains("duplicate profile")
        }
        check(dupRejected, "duplicate profile names must be rejected")
    }

    private static func testHotKeyParsingAndValidation() throws {
        let spec = try HotKeySpec.parse("Cmd + Opt + M")
        check(spec.canonical == "opt+cmd+m", "expected canonical opt+cmd+m, got \(spec.canonical)")
        check(spec.symbolDisplay == "⌥⌘M", "expected ⌥⌘M, got \(spec.symbolDisplay)")
        check(spec.command && spec.option && !spec.control && !spec.shift, "modifier mismatch")
        check(spec.keyCode == 46, "expected keyCode 46 for M")

        let fnSpec = try HotKeySpec.parse("ctrl+shift+f8")
        check(fnSpec.symbolDisplay == "⌃⇧F8" && fnSpec.keyCode == 100, "function key parsing failed")

        for invalid in ["m", "shift+m", "cmd+unknownkey", "cmd+a+b"] {
            var threw = false
            do {
                _ = try HotKeySpec.parse(invalid)
            } catch {
                threw = true
            }
            check(threw, "invalid hotkey '\(invalid)' must be rejected")
        }
    }

    @MainActor
    private static func testIconsProvideMultiScaleRepresentationsAndDistinctBitmaps() {
        var digests = Set<Data>()
        for badge in MenuBarIcon.Badge.allCases {
            let img = MenuBarIcon.image(badge)
            check(img.isTemplate, "menu bar icon must be a template image")
            check(img.representations.count == 3, "expected 1x, 2x, 3x representations")
            let png = MenuBarIcon.png(badge)
            check(png != nil, "expected PNG data for \(badge.rawValue)")
            if let png { digests.insert(png) }
        }
        check(digests.count == MenuBarIcon.Badge.allCases.count, "menu bar icon badges must be visually distinct")
        check(AppIcon.png(pixels: 64) != nil, "AppIcon must render PNG data")
    }
}
