import UIKit

/// Fetches and caches remote images (posters, backdrops, logos) for
/// `AsyncRemoteImage` and `BackdropLogoOverlay`.
///
/// Replaces `AsyncImage`, which has no retry: one transient failure leaves it
/// in `.failure` for its view's lifetime. Home is where that bites — hero plus
/// several rails fire a burst of concurrent requests at launch, against a
/// server that may be resizing images on the fly.
///
/// Adds retry with backoff (transient failures only, not a 404), a byte-cost
/// budgeted in-memory `NSCache`, a `URLCache`-backed session for cross-launch
/// reuse, and in-flight de-duplication so concurrent requests for one URL
/// share a single fetch.
actor RemoteImageLoader {
    static let shared = RemoteImageLoader()

    /// Modest on purpose: this runs during Home's initial burst, where
    /// retrying harder competes for the same connections.
    static let defaultMaxAttempts = 4

    /// Attempt `n` waits `retryBaseDelay * 2^n` — 0.5s/1s/2s, ~3.5s total.
    static let defaultRetryBaseDelay: Duration = .milliseconds(500)

    /// Larger budget (~9s over 5 attempts) for the one hero backdrop/logo per
    /// screen, via `AsyncRemoteImage.RetryPatience.extended`. Not the default:
    /// applying it to every rail image would worsen a cold server's burst.
    static let heroMaxAttempts = 5
    static let heroRetryBaseDelay: Duration = .milliseconds(600)

    /// Working set for several dozen rails' worth of artwork. A count-only
    /// limit let the cache reach ~365MB, since a 1600px backdrop and a 130pt
    /// thumbnail count the same against it.
    static let defaultTotalCostLimit = 150 * 1024 * 1024

    nonisolated let session: URLSession
    private let maxAttempts: Int
    private let retryBaseDelay: Duration
    /// `nonisolated(unsafe)` is safe — `NSCache` is thread-safe — and lets
    /// `cachedImage(for:)` answer with no actor hop, which callers seeding a
    /// view's initial `@State` need (see `LogoImageView.init`): a `Task`
    /// schedules its body rather than running it before first render.
    nonisolated(unsafe) private let memoryCache = NSCache<NSURL, UIImage>()
    private var inFlightTasks: [URL: Task<UIImage, Error>] = [:]

    /// Defaults to a dedicated session tuned for bursts of concurrent image
    /// requests. The tuning parameters are injectable so tests can exercise
    /// retry without real delays and eviction without 150MB of real images.
    init(
        session: URLSession? = nil,
        maxAttempts: Int = RemoteImageLoader.defaultMaxAttempts,
        retryBaseDelay: Duration = RemoteImageLoader.defaultRetryBaseDelay,
        totalCostLimit: Int = RemoteImageLoader.defaultTotalCostLimit
    ) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 20
            // Above iOS's default of 6: Home's first paint fires hero plus
            // several rails at once, and the headroom reduces queuing.
            configuration.httpMaximumConnectionsPerHost = 8
            configuration.urlCache = URLCache(
                memoryCapacity: 32 * 1024 * 1024,
                diskCapacity: 256 * 1024 * 1024
            )
            configuration.requestCachePolicy = .useProtocolCachePolicy
            // No-op outside a UI test run. `URLProtocol.registerClass` only
            // reaches `URLSession.shared`, so this session must opt in
            // explicitly or every image escapes to the network.
            #if DEBUG
            UITestHarness.decorate(configuration)
            #endif
            self.session = URLSession(configuration: configuration, delegate: ServerTrustDelegate.shared, delegateQueue: nil)
        }
        self.maxAttempts = maxAttempts
        self.retryBaseDelay = retryBaseDelay
        // `totalCostLimit` is the binding limit; `countLimit` is only a guard
        // against pathologically many tiny images. At the ~700KB average
        // measured here, 500 items exceed the cost limit first.
        memoryCache.countLimit = 500
        memoryCache.totalCostLimit = totalCostLimit
    }

    /// `url` without its `ApiKey`: which image it is, whoever asks for it.
    ///
    /// The key for the memory cache and in-flight requests, and the URL sent,
    /// which `URLCache` keys on. Every sign-in issues a new token, each launch
    /// included, so with the token in the key the same image was fetched
    /// again after every one.
    nonisolated static func imageIdentity(of url: URL) -> URL {
        // The percent-encoded items, so nothing else in the URL is re-encoded.
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems else { return url }
        let kept = items.filter { $0.name != "ApiKey" }
        guard kept.count != items.count else { return url }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url ?? url
    }

    /// Whether two URLs are the same image, whatever token each carries.
    nonisolated static func isSameImage(_ lhs: URL?, _ rhs: URL?) -> Bool {
        lhs == rhs || lhs.map(imageIdentity(of:)) == rhs.map(imageIdentity(of:))
    }

    /// The request for `url`: its `ApiKey`, if it has one, sent in the
    /// `Authorization` header as `JellyfinAPIClient` sends it.
    nonisolated static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: imageIdentity(of: url))
        let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "ApiKey" }?.value
        if let token, !token.isEmpty {
            request.setValue(JellyfinAuthorization.headerValue(token: token), forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// What a view showing `url` does when its load runs.
    enum LoadStep {
        /// It already holds this image: nothing to do.
        case keepHeld
        case show(UIImage)
        case fetch
    }

    /// `heldURL` is the URL of the image the view is drawing, `nil` if none.
    ///
    /// A view's `.task(id: url)` runs again each time the view reappears (a
    /// page popped back to, the player closed), not once per URL. The cache
    /// may have dropped the image by then, and fetching it again blanked a
    /// picture the view was still holding.
    nonisolated func loadStep(for url: URL, holding heldURL: URL?) -> LoadStep {
        if let heldURL, Self.isSameImage(heldURL, url) { return .keepHeld }
        if let cached = cachedImage(for: url) { return .show(cached) }
        return .fetch
    }

    /// Synchronous cache peek — neither joins nor starts a fetch.
    nonisolated func cachedImage(for url: URL) -> UIImage? {
        #if DEBUG
        if UITestHarness.bypassesImageCache(for: url) { return nil }
        #endif
        return memoryCache.object(forKey: Self.imageIdentity(of: url) as NSURL)
    }

    /// Returns the decoded image at `url` from cache, an in-flight request, or
    /// a fresh fetch with retry. Throws if every attempt fails.
    ///
    /// `maxAttempts`/`retryBaseDelay` override this instance's defaults for one
    /// call (see `heroMaxAttempts`). Concurrent callers requesting the same URL
    /// with different overrides share one task, so the first caller's win.
    func image(for url: URL, maxAttempts: Int? = nil, retryBaseDelay: Duration? = nil) async throws -> UIImage {
        #if DEBUG
        // A UI test's held logo: every caller makes, and waits on, its own
        // request (see `UITestHarness.bypassesImageCache(for:)`).
        if UITestHarness.bypassesImageCache(for: url) {
            return try await Self.fetchWithRetry(
                url: url,
                session: session,
                maxAttempts: maxAttempts ?? self.maxAttempts,
                retryBaseDelay: retryBaseDelay ?? self.retryBaseDelay
            )
        }
        #endif
        let key = Self.imageIdentity(of: url)
        if let cached = memoryCache.object(forKey: key as NSURL) {
            return cached
        }
        if let existing = inFlightTasks[key] {
            return try await existing.value
        }

        let resolvedMaxAttempts = maxAttempts ?? self.maxAttempts
        let resolvedRetryBaseDelay = retryBaseDelay ?? self.retryBaseDelay
        let task = Task<UIImage, Error> { [session] in
            try await Self.fetchWithRetry(
                url: url,
                session: session,
                maxAttempts: resolvedMaxAttempts,
                retryBaseDelay: resolvedRetryBaseDelay
            )
        }
        inFlightTasks[key] = task
        defer { inFlightTasks[key] = nil }

        let image = try await task.value
        memoryCache.setObject(image, forKey: key as NSURL, cost: Self.estimatedByteCost(of: image))
        return image
    }

    /// Approximate decoded size, as the backing pixel buffer's own extent.
    /// Eviction needs proportionality, not precision, so this avoids the
    /// re-encode a `pngData()`-style measurement would cost.
    private nonisolated static func estimatedByteCost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// Runs off the actor so slow or failing requests don't block cache reads;
    /// only `image(for:)`'s cache and de-dup bookkeeping needs isolation.
    private nonisolated static func fetchWithRetry(
        url: URL,
        session: URLSession,
        maxAttempts: Int,
        retryBaseDelay: Duration
    ) async throws -> UIImage {
        let request = Self.request(for: url)
        var lastError: Error = URLError(.unknown)
        for attempt in 0..<maxAttempts {
            do {
                let (data, response) = try await session.data(for: request, delegate: ServerTrustDelegate.forTasks(on: session))
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                guard let image = UIImage(data: data) else {
                    throw URLError(.cannotDecodeContentData)
                }
                return image
            } catch {
                lastError = error
                if attempt < maxAttempts - 1 {
                    try? await Task.sleep(for: retryBaseDelay * (1 << attempt))
                }
            }
        }
        throw lastError
    }
}
