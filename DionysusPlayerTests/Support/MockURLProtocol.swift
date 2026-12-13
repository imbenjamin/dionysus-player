import Foundation
@testable import Dionysus

/// A `URLProtocol` stub that intercepts every request made on a session
/// configured with it, so tests can script `JellyfinAPIClient`'s responses
/// instead of talking to a real server.
///
/// Usage: create a session with `MockURLProtocol.makeSession()`, inject it
/// into a `JellyfinAPIClient`, then set `requestHandler` before making the
/// call under test. Reset it in `tearDown()` so one test's stub can't leak
/// into the next.
final class MockURLProtocol: URLProtocol {
    struct UnhandledRequest: Error {}

    /// Inspects the outgoing request and returns the response/body to hand
    /// back, or throws to simulate a transport failure.
    ///
    /// Every static here is behind `lock`: a request a test left in flight
    /// reads them on the URL loading thread while the next `tearDown()` resets
    /// them on the main thread, and that unsynchronized release crashed the
    /// test process (#539, caught by Thread Sanitizer).
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))? {
        get { lock.withLock { _requestHandler } }
        set { lock.withLock { _requestHandler = newValue } }
    }
    nonisolated(unsafe) private static var _requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    /// The most recent request this protocol saw, for tests that want to
    /// assert on method/headers/query rather than just the decoded result.
    static var lastRequest: URLRequest? {
        get { lock.withLock { _lastRequest } }
        set { lock.withLock { _lastRequest = newValue } }
    }
    nonisolated(unsafe) private static var _lastRequest: URLRequest?

    /// Thrown for a request that belongs to an earlier test (its session was
    /// made before the last `reset()`) or that carries no generation at all
    /// while `acceptsUnmarkedRequests` is false.
    struct StaleRequest: Error {}

    static let generationHeader = "X-MockURLProtocol-Generation"

    /// Bumped by `reset()`. Each session from `makeSession()` stamps its
    /// requests with the generation it was made in, so a late request from a
    /// finished test can't reach the next test's handler.
    static var generation: Int {
        get { lock.withLock { _generation } }
        set { lock.withLock { _generation = newValue } }
    }
    nonisolated(unsafe) private static var _generation = 0

    /// For tests that register the mock process-wide (`URLSession.shared`
    /// requests can't be stamped). Set it in `setUp`; `reset()` clears it.
    static var acceptsUnmarkedRequests: Bool {
        get { lock.withLock { _acceptsUnmarkedRequests } }
        set { lock.withLock { _acceptsUnmarkedRequests = newValue } }
    }
    nonisolated(unsafe) private static var _acceptsUnmarkedRequests = false

    /// Requests this answers `true` for get no response until
    /// `releaseHeldRequests()`, so a test can make one request's answer
    /// arrive after another's. Blocking inside `requestHandler` instead stalls
    /// every request: the session loads them all on one thread.
    static var holdsRequest: ((URLRequest) -> Bool)? {
        get { lock.withLock { _holdsRequest } }
        set { lock.withLock { _holdsRequest = newValue } }
    }
    nonisolated(unsafe) private static var _holdsRequest: ((URLRequest) -> Bool)?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [(MockURLProtocol, Thread)] = []

    /// How many requests are held now, for a test that must wait until one
    /// is on its way before sending the next.
    static var heldCount: Int {
        lock.withLock { held.count }
    }

    /// Answers every held request through `requestHandler`, each on the thread
    /// that started loading it, as `URLProtocol` requires. Safe to call from
    /// inside `requestHandler`: the answers run after it returns.
    static func releaseHeldRequests() {
        let released = lock.withLock {
            defer { held = [] }
            return held
        }
        for (loader, thread) in released {
            loader.perform(#selector(answer), on: thread, with: nil, waitUntilDone: false,
                           modes: [RunLoop.Mode.common.rawValue])
        }
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        configuration.httpAdditionalHeaders = [generationHeader: String(generation)]
        return URLSession(configuration: configuration)
    }

    /// Call from `tearDown()` so a forgotten stub doesn't affect later tests.
    static func reset() {
        lock.withLock {
            _generation += 1
            _requestHandler = nil
            _lastRequest = nil
            _acceptsUnmarkedRequests = false
            _holdsRequest = nil
            held = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let stamp = request.value(forHTTPHeaderField: MockURLProtocol.generationHeader) {
            guard Int(stamp) == MockURLProtocol.generation else {
                client?.urlProtocol(self, didFailWithError: StaleRequest())
                return
            }
        } else if !MockURLProtocol.acceptsUnmarkedRequests {
            client?.urlProtocol(self, didFailWithError: StaleRequest())
            return
        }
        MockURLProtocol.lastRequest = request
        if MockURLProtocol.holdsRequest?(request) == true {
            MockURLProtocol.lock.withLock { MockURLProtocol.held.append((self, Thread.current)) }
            return
        }
        answer()
    }

    @objc private func answer() {
        // Checked again, with the handler in the same locked read: a request
        // held, or descheduled since `startLoading()`, can outlive its test.
        let (handler, generation) = MockURLProtocol.lock.withLock {
            (MockURLProtocol._requestHandler, MockURLProtocol._generation)
        }
        if let stamp = request.value(forHTTPHeaderField: MockURLProtocol.generationHeader), Int(stamp) != generation {
            client?.urlProtocol(self, didFailWithError: StaleRequest())
            return
        }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: UnhandledRequest())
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

extension URLRequest {
    /// Flattens this request's query items into a `[String: String]` for
    /// easy assertions. Deliberately a plain, non-isolated computed property
    /// (not a method on some `@MainActor` test class) so it's safe to call
    /// from inside a `MockURLProtocol.requestHandler`, which the URL Loading
    /// System invokes off the main actor.
    var queryDictionary: [String: String] {
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    /// `httpBody` reads back as `nil` here even when the client set it:
    /// `URLSession`'s async `data(for:)` moves the payload into
    /// `httpBodyStream` before handing the request to a custom
    /// `URLProtocol`. This drains whichever one is actually populated, so
    /// tests can assert on the request body regardless of which API sent it.
    var capturedHTTPBody: Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let bytesRead = stream.read(&buffer, maxLength: bufferSize)
            guard bytesRead > 0 else { break }
            data.append(buffer, count: bytesRead)
        }
        return data
    }
}

extension MockURLProtocol {
    /// Convenience for the common case: encode a Jellyfin-shaped JSON body
    /// with a status code, keyed to the request's own URL.
    static func jsonResponse(for request: URLRequest, status: Int = 200, body: Data) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, body)
    }

    static func encodedJSONResponse<T: Encodable>(for request: URLRequest, status: Int = 200, value: T) throws -> (HTTPURLResponse, Data) {
        jsonResponse(for: request, status: status, body: try JellyfinJSON.encoder.encode(value))
    }
}
