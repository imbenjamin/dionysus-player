import XCTest
import UIKit
@testable import Dionysus

/// Exercises `RemoteImageLoader` against `MockURLProtocol` — the same
/// fake-server seam `JellyfinAPIClientTests` uses — so retry, caching, and
/// de-duplication behavior is verified without a real network.
final class RemoteImageLoaderTests: XCTestCase {
    private let url = URL(string: "https://example.com/Items/1/Images/Primary")!

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeLoader(maxAttempts: Int = 3) -> RemoteImageLoader {
        RemoteImageLoader(
            session: MockURLProtocol.makeSession(),
            maxAttempts: maxAttempts,
            // Real backoff delays would make the retry/exhaustion tests slow
            // (and the dedup/success tests don't hit this path at all) —
            // near-zero so the whole suite stays fast.
            retryBaseDelay: .milliseconds(1)
        )
    }

    private nonisolated static func makeImageData() -> Data {
        // Explicit scale 1 — PNG data doesn't carry scale metadata, so
        // decoding it back via `UIImage(data:)` always assumes scale 1
        // regardless of what scale this was rendered at. Without pinning
        // this, the renderer defaults to the simulator's screen scale (e.g.
        // 3x), and the round-tripped image's `.size` would come back as
        // pixel dimensions instead of the intended point size.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format)
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        return image.pngData()!
    }

    // MARK: - Success

    func test_image_returnsDecodedImageOnFirstSuccess() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            counter.increment()
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }

        let image = try await makeLoader().image(for: url)

        XCTAssertEqual(image.size, CGSize(width: 2, height: 2))
        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - Retry

    func test_image_retriesTransientFailureThenSucceeds() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            let attempt = counter.increment()
            // Fail the first two attempts (connection-lost style transport
            // error), succeed on the third.
            if attempt < 3 {
                throw URLError(.networkConnectionLost)
            }
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }

        let image = try await makeLoader(maxAttempts: 3).image(for: url)

        XCTAssertEqual(image.size, CGSize(width: 2, height: 2))
        XCTAssertEqual(counter.count, 3)
    }

    func test_image_retriesOnServerErrorStatusCode() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            let attempt = counter.increment()
            if attempt < 2 {
                return MockURLProtocol.jsonResponse(for: request, status: 503, body: Data())
            }
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }

        let image = try await makeLoader().image(for: url)

        XCTAssertEqual(image.size, CGSize(width: 2, height: 2))
        XCTAssertEqual(counter.count, 2)
    }

    func test_image_throwsAfterExhaustingAllRetries() async {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { request in
            counter.increment()
            throw URLError(.timedOut)
        }

        do {
            _ = try await makeLoader(maxAttempts: 3).image(for: url)
            XCTFail("Expected image(for:) to throw after exhausting retries")
        } catch {
            XCTAssertEqual(counter.count, 3)
        }
    }

    // MARK: - Per-call retry overrides

    /// `image(for:maxAttempts:retryBaseDelay:)`'s per-call overrides
    /// (used by `AsyncRemoteImage.RetryPatience.extended` for the hero
    /// backdrop/logo) must win over this instance's own configured
    /// defaults — configure the loader for only 2 attempts, but request 4
    /// for this one call, and confirm all 4 actually happen rather than
    /// stopping at the instance's own smaller budget.
    func test_image_perCallMaxAttemptsOverridesInstanceDefault() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { request in
            counter.increment()
            throw URLError(.timedOut)
        }

        do {
            _ = try await makeLoader(maxAttempts: 2).image(for: url, maxAttempts: 4, retryBaseDelay: .milliseconds(1))
            XCTFail("Expected image(for:) to throw after exhausting the overridden retry count")
        } catch {
            XCTAssertEqual(counter.count, 4)
        }
    }

    // MARK: - Caching

    func test_image_secondCallForSameURLIsServedFromCacheWithoutHittingNetwork() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            counter.increment()
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }
        let loader = makeLoader()

        _ = try await loader.image(for: url)
        _ = try await loader.image(for: url)

        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - Access tokens

    private func imageURL(token: String?, tag: String = "t1") throws -> URL {
        let images = ImageURLBuilder(baseURL: URL(string: "https://example.com")!, accessToken: token)
        return try XCTUnwrap(images.url(itemID: "1", imageType: "Backdrop", tag: tag, maxWidth: 1600))
    }

    func test_imageIdentity_dropsOnlyTheToken() throws {
        XCTAssertEqual(RemoteImageLoader.imageIdentity(of: try imageURL(token: "a")), try imageURL(token: nil))
        XCTAssertEqual(
            RemoteImageLoader.imageIdentity(of: URL(string: "https://example.com/a.jpg?ApiKey=a")!).absoluteString,
            "https://example.com/a.jpg"
        )
        let other = URL(string: "https://example.com/a.jpg?name=x%2By%20z")!
        XCTAssertEqual(RemoteImageLoader.imageIdentity(of: other), other)
    }

    func test_isSameImage_ignoresTheTokenButNotTheTag() throws {
        XCTAssertTrue(RemoteImageLoader.isSameImage(try imageURL(token: "a"), try imageURL(token: "b")))
        XCTAssertFalse(RemoteImageLoader.isSameImage(try imageURL(token: "a"), try imageURL(token: "a", tag: "t2")))
        XCTAssertFalse(RemoteImageLoader.isSameImage(try imageURL(token: "a"), nil))
        XCTAssertTrue(RemoteImageLoader.isSameImage(nil, nil))
    }

    /// The sent URL is what `URLCache` keys on, so it must not carry the token.
    func test_image_sendsTheTokenInTheHeaderNotTheURL() async throws {
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            MockURLProtocol.jsonResponse(for: request, body: imageData)
        }

        _ = try await makeLoader().image(for: try imageURL(token: "tok"))

        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.url, try imageURL(token: nil))
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"), JellyfinAuthorization.headerValue(token: "tok"))
    }

    /// An image from elsewhere (a YouTube still) must not be sent our header.
    func test_request_withoutATokenHasNoAuthorizationHeader() {
        XCTAssertNil(RemoteImageLoader.request(for: url).value(forHTTPHeaderField: "Authorization"))
    }

    func test_image_isServedFromCacheAfterTheTokenChanges() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            counter.increment()
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }
        let loader = makeLoader()

        let first = try await loader.image(for: try imageURL(token: "old"))
        let second = try await loader.image(for: try imageURL(token: "new"))

        XCTAssertTrue(first === second)
        XCTAssertTrue(loader.cachedImage(for: try imageURL(token: "newer")) === first)
        XCTAssertEqual(counter.count, 1)
    }

    // MARK: - What a view does when its load runs

    /// A page returned to after the cache dropped its backdrop: the view
    /// still holds the picture, so it isn't blanked and fetched again.
    func test_loadStep_keepsAHeldImageTheCacheHasDropped() throws {
        let loader = makeLoader()
        let held = try imageURL(token: "old")
        XCTAssertNil(loader.cachedImage(for: held))

        for url in [held, try imageURL(token: "new")] {
            guard case .keepHeld = loader.loadStep(for: url, holding: held) else {
                return XCTFail("Expected the held image to be kept for \(url)")
            }
        }
    }

    func test_loadStep_fetchesWhenNothingOrAnotherImageIsHeld() throws {
        let loader = makeLoader()
        let url = try imageURL(token: "a")

        for held in [nil, try imageURL(token: "a", tag: "t2")] {
            guard case .fetch = loader.loadStep(for: url, holding: held) else {
                return XCTFail("Expected a fetch while holding \(String(describing: held))")
            }
        }
    }

    func test_loadStep_showsACachedImageInPlaceOfAnother() async throws {
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            MockURLProtocol.jsonResponse(for: request, body: imageData)
        }
        let loader = makeLoader()
        let url = try imageURL(token: "a")
        let image = try await loader.image(for: url)

        guard case .show(let shown) = loader.loadStep(for: url, holding: try imageURL(token: "a", tag: "t2")) else {
            return XCTFail("Expected the cached image")
        }
        XCTAssertTrue(shown === image)
    }

    // MARK: - De-duplication

    func test_image_concurrentRequestsForSameURLShareOneNetworkCall() async throws {
        let counter = RequestCounter()
        MockURLProtocol.requestHandler = { [imageData = Self.makeImageData()] request in
            counter.increment()
            return MockURLProtocol.jsonResponse(for: request, body: imageData)
        }
        let loader = makeLoader()
        // Copied to a local rather than referencing `self.url` directly —
        // under Swift 6 strict concurrency, `async let` spawns a child task
        // and capturing a property off the (non-Sendable) XCTestCase `self`
        // into it is flagged as a potential data race even though nothing
        // else touches it concurrently here.
        let requestURL = url

        async let first = loader.image(for: requestURL)
        async let second = loader.image(for: requestURL)
        let (firstImage, secondImage) = try await (first, second)

        XCTAssertEqual(firstImage.size, CGSize(width: 2, height: 2))
        XCTAssertEqual(secondImage.size, CGSize(width: 2, height: 2))
        XCTAssertEqual(counter.count, 1)
    }
}

/// Thread-safe request counter — `MockURLProtocol.requestHandler` runs on
/// whatever background queue the URL Loading System chooses, and the
/// de-duplication test deliberately issues concurrent requests, so a plain
/// `var` isn't safe here.
private final class RequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
