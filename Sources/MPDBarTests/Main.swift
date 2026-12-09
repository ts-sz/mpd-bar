import AppKit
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
    private static func check(_ condition: @autoclosure () -> Bool, _ message: String,
                              file: String = #fileID, line: Int = #line) {
        if !condition() {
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
        testMPDFramingAndLossyUTF8()
        testMPDQuotingPreventsCommandInjection()
        try testConfigPermissionsAndMissingKeyDiagnostics()
        testIconsProvideMultiScaleRepresentationsAndDistinctBitmaps()
        print("OK (6 test suites passed)")
    }

    @MainActor
    private static func testMopidyOutOfOrderBatchAndHeaders() async throws {
        StubURLProtocol.box.set { req in
            StubURLProtocol.box.record(headers: req.allHTTPHeaderFields ?? [:])
            let raw = bodyData(of: req)
            let calls = (try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]]) ?? []
            check(calls.count == 5, "expected 5 batched JSON-RPC calls, got \(calls.count)")
            // Reversed order verifies JSON-RPC `id` correlation rather than array index assumption.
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

    private static func testMPDFramingAndLossyUTF8() {
        var partial = Data("file: http://radio.example/live\nTitle: Caf".utf8)
        check(!MPDConnection.isComplete(partial), "partial MPD frame must not report complete")

        partial.append(contentsOf: [0xE9]) // invalid standalone Latin-1 byte in UTF-8 stream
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
