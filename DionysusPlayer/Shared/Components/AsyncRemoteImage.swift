import SwiftUI
import UIKit

/// Loads a remote image via `RemoteImageLoader` (retry-with-backoff,
/// in-memory + disk caching, in-flight de-duplication — see that type's doc
/// comment for why plain `AsyncImage` wasn't sufficient) with consistent
/// placeholder/failure styling, used everywhere posters, backdrops, and
/// logos are shown.
struct AsyncRemoteImage: View {
    /// How many attempts/how much backoff `RemoteImageLoader` should give
    /// this particular image before giving up — see that type's
    /// `heroMaxAttempts`/`heroRetryBaseDelay` doc comments. `.standard`
    /// (the default) uses the loader's own configured defaults; `.extended`
    /// is reserved for the single most prominent image per screen (the
    /// hero backdrop/logo), which is worth spending extra attempts on.
    enum RetryPatience {
        case standard
        case extended
    }

    var url: URL?
    var contentMode: ContentMode = .fill
    /// The SF Symbol `MediaPlaceholderBox` shows while this image is
    /// loading or has failed — pass a content-representative glyph (e.g.
    /// `BaseItemKind.placeholderSystemImage`) rather than leaving the
    /// generic default wherever the caller knows what kind of content this
    /// is.
    var placeholderSystemImage: String = "photo"
    var glyphSize: CGFloat = 28
    var retryPatience: RetryPatience = .standard
    /// `false` draws nothing while loading or after a failure, for an image
    /// that sits behind a whole page (the Apple TV detail backdrop), where a
    /// glyph in mid-screen reads as broken.
    var showsPlaceholder = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase

    /// Seeds `phase` synchronously from whatever's already in
    /// `RemoteImageLoader`'s in-memory cache, rather than always starting
    /// at `.empty` and waiting for `.task` to run. Matters for any view
    /// whose identity gets recreated for an already-loaded image — e.g.
    /// scrolling a rail out of view and back (a `LazyHStack` tears down and
    /// rebuilds offscreen rows), or the same poster appearing in two rails
    /// — where without this, a fresh `AsyncRemoteImage` always started
    /// blank and replayed the placeholder-then-fade even though the image
    /// was already decoded and sitting in memory. Same fix as
    /// `LogoImageView`'s `init`, which hit the identical symptom on the
    /// hero rail's loop-wrap first.
    init(
        url: URL?,
        contentMode: ContentMode = .fill,
        placeholderSystemImage: String = "photo",
        glyphSize: CGFloat = 28,
        retryPatience: RetryPatience = .standard,
        showsPlaceholder: Bool = true
    ) {
        self.showsPlaceholder = showsPlaceholder
        self.url = url
        self.contentMode = contentMode
        self.placeholderSystemImage = placeholderSystemImage
        self.glyphSize = glyphSize
        self.retryPatience = retryPatience
        if let url, let cached = RemoteImageLoader.shared.cachedImage(for: url) {
            _phase = State(initialValue: .success(cached, url: url))
        } else if url == nil {
            // No URL to even try — e.g. a cast member with no image tag at
            // all. Settled from the start, not "loading": there's nothing
            // in flight for the shimmer to be indicating.
            _phase = State(initialValue: .failure)
        } else {
            _phase = State(initialValue: .empty)
        }
    }

    private enum Phase: Equatable {
        case empty
        /// `url` is where the image came from, so a load that runs again for
        /// it keeps it (`RemoteImageLoader.loadStep(for:holding:)`).
        case success(UIImage, url: URL)
        case failure

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.empty, .empty), (.failure, .failure): true
            case (.success(let l, _), .success(let r, _)): l === r
            default: false
            }
        }
    }

    var body: some View {
        content
            .animation(reduceMotion ? nil : .default, value: phase)
            .task(id: url) { await load() }
    }

    /// How far a load has got, for `fill(_:showsPlaceholder:)`.
    enum LoadState {
        case loading
        case loaded
        case failed
    }

    /// What the view draws.
    enum Fill: Equatable {
        case image
        case nothing
        /// The shimmering glyph: a fetch is still outstanding.
        case loadingGlyph
        /// The static glyph: it failed, or there was nothing to fetch.
        case settledGlyph
    }

    static func fill(_ state: LoadState, showsPlaceholder: Bool) -> Fill {
        // One `where` per pattern: written once after `.loading, .failed`
        // it bound to `.failed` alone, and a loading image drew nothing.
        switch state {
        case .loaded: .image
        case .loading where !showsPlaceholder, .failed where !showsPlaceholder: .nothing
        case .loading: .loadingGlyph
        case .failed: .settledGlyph
        }
    }

    private var loadState: LoadState {
        switch phase {
        case .empty: .loading
        case .success: .loaded
        case .failure: .failed
        }
    }

    @ViewBuilder
    private var content: some View {
        switch Self.fill(loadState, showsPlaceholder: showsPlaceholder) {
        case .image:
            if case .success(let uiImage, _) = phase {
                Image(uiImage: uiImage).resizable().aspectRatio(contentMode: contentMode)
            }
        case .nothing:
            Color.clear
        case .loadingGlyph:
            MediaPlaceholderBox(systemImage: placeholderSystemImage, glyphSize: glyphSize, isSettled: false)
                .modifier(StandsInForImage())
        case .settledGlyph:
            MediaPlaceholderBox(systemImage: placeholderSystemImage, glyphSize: glyphSize, isSettled: true)
                .modifier(StandsInForImage())
        }
    }

    /// On tvOS the placeholder sits over an empty image, so a tile without
    /// artwork reads to VoiceOver as one with it. VoiceOver's read-ahead
    /// passes over a tile that holds an image and read one that didn't:
    /// whenever Right found nothing past a rail's end it spoke that tile's
    /// name, though focus stayed put (M5; measured with the image moved
    /// between tiles, and an image trait alone didn't do it).
    private struct StandsInForImage: ViewModifier {
        func body(content: Content) -> some View {
            #if os(tvOS)
            content.background { Image(uiImage: UIImage()).resizable() }
            #else
            content
            #endif
        }
    }

    private var heldURL: URL? {
        if case .success(_, let url) = phase { return url }
        return nil
    }

    private func load() async {
        guard let url else {
            // See `init`'s identical reasoning — no URL means nothing to
            // load, so this is a settled, static state, not "in progress."
            phase = .failure
            return
        }
        // Resolved synchronously unless a fetch is needed, rather than through
        // the `async` `image(for:)` and its actor hop, so an image already
        // held or cached never passes through a blank `.empty` frame.
        switch RemoteImageLoader.shared.loadStep(for: url, holding: heldURL) {
        case .keepHeld:
            return
        case .show(let cached):
            phase = .success(cached, url: url)
            return
        case .fetch:
            phase = .empty
        }
        do {
            let image: UIImage
            switch retryPatience {
            case .standard:
                image = try await RemoteImageLoader.shared.image(for: url)
            case .extended:
                image = try await RemoteImageLoader.shared.image(
                    for: url,
                    maxAttempts: RemoteImageLoader.heroMaxAttempts,
                    retryBaseDelay: RemoteImageLoader.heroRetryBaseDelay
                )
            }
            guard !Task.isCancelled else { return }
            phase = .success(image, url: url)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failure
        }
    }
}
