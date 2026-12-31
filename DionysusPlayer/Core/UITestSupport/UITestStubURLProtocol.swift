#if DEBUG
import Foundation
import os
import Security
import UIKit

/// Serves `UITestFixtureLibrary` in place of a real Jellyfin server.
///
/// Installed process-wide via `URLProtocol.registerClass`, which covers
/// `JellyfinAPIClient`: `AppState` never passes it a session, so every API call
/// runs on `URLSession.shared`. The sessions that aren't shared —
/// `RemoteImageLoader`'s and `DownloadManager`'s — insert this class into their
/// own `protocolClasses` via `UITestHarness.decorate(_:)`.
///
/// Declarative rather than closure-driven like the unit suite's
/// `MockURLProtocol`, because XCUITest runs assertions in a separate process
/// and no `requestHandler` can cross that boundary. Behaviour varies only by the
/// launch-time `UITestScenario`.
///
/// `@unchecked Sendable` so `.slowLogoImage`'s delayed delivery can hop to
/// a background queue (see `startLoading()`). `URLProtocol` isn't `Sendable`
/// and this subclass adds no mutable state of its own — the closure only
/// reads immutable request data and calls `client`, which `URLSession`
/// already expects from an arbitrary thread.
final class UITestStubURLProtocol: URLProtocol, @unchecked Sendable {
    // MARK: - URLProtocol

    override class func canInit(with request: URLRequest) -> Bool {
        // Everything is intercepted: a UI test reaching the real network is a
        // bug, not a fallback, so there is no passthrough.
        UITestConfiguration.isActive
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            finish(.failure(URLError(.badURL)))
            return
        }

        let scenario = UITestConfiguration.scenario
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        if scenario == .offline {
            finish(.failure(URLError(.notConnectedToInternet)))
            return
        }

        // An `https://` request presents the scenario's certificate to the
        // app's own trust registry, as a TLS challenge would (#466): one the
        // registry accepts is served like `http://`; anything else fails as a
        // certificate the system refuses, carrying it as the peer trust, and
        // the registry reports the refusal for the configured server, which
        // raises the changed-certificate warning. What `ServerSetupViewModel`
        // offers to trust, and its plain-HTTP fallback for a discovered
        // server, both start here.
        if url.scheme?.lowercased() == "https", !Self.registryAccepts(url, scenario: scenario) {
            finish(.failure(Self.certificateFailure(for: url, scenario: scenario)))
            return
        }

        if scenario == .customHTTPPort, url.port == ServerSetupViewModel.defaultHTTPPort {
            finish(.failure(URLError(.cannotConnectToHost)))
            return
        }

        // Images resolve before scenario gating: an error scenario is about the
        // data endpoints, and failing artwork too would park every assertion on
        // a placeholder. `.slowLogoImage` is the one exception.
        if path.contains("/Images/") || path.hasSuffix("/Branding/Splashscreen") {
            if UITestHarness.isHeldSlowLogo(url) {
                // Held from *this* request, so each `LogoImageView` asking
                // for the logo starts its own clock: `RemoteImageLoader`
                // neither caches these logos nor shares one request between
                // callers under this scenario
                // (`UITestHarness.bypassesImageCache(for:)`).
                //
                // Scheduled on a background queue, *never* `Thread.sleep`ed
                // here. `startLoading()` runs on one serial queue per
                // `URLSession`, so sleeping in it delays every other request
                // on that session too, not just this one — measured
                // directly: twelve concurrent 4s requests finished 4s apart,
                // 48s in total, rather than all together at 4s. Every
                // logo-bearing item on Home asks `RemoteImageLoader`'s
                // session for a `/Images/Logo` of its own, so the blocking
                // version pushed the single logo `HeroLogoFallbackUITests`
                // watches tens of seconds out and left its fallback text up
                // past the assertion's budget — the cause of that suite's
                // intermittent failures in `UITests-Full`.
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowLogoImageDelay) {
                    self.finish(.success((200, Self.placeholderPNG, "image/png")))
                }
                return
            }
            if scenario == .missingTileArtwork, path.contains("/Items/\(UITestFixtureIdentity.partWatchedMovieID)/Images/") {
                finish(.success((404, Data(), "text/plain")))
                return
            }
            // A profile picture can be a transparent PNG (the demo server's
            // is), which `UserAvatar` must not let its monogram show through.
            if path.contains("/Users/") {
                finish(.success((200, Self.transparentPNG, "image/png")))
                return
            }
            finish(.success((200, Self.placeholderPNG, "image/png")))
            return
        }

        // Font attachments, answered before the scenario gate for the same
        // reason images are: they are a decoration on the subtitle, and failing
        // them under `.serverError` would only obscure whatever that scenario
        // is really about.
        //
        // Handled here rather than in `data(forPath:)` because `.slowSubtitleFonts`
        // needs a delayed delivery, which that synchronous switch can't express.
        if path.contains("/Attachments/") {
            if scenario == .slowSubtitleFonts {
                // Background queue, never `Thread.sleep` — see the
                // `.slowLogoImage` branch above for what blocking here costs.
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowFontAttachmentDelay) {
                    self.finish(.success((200, Self.fontAttachmentBytes, "application/x-truetype-font")))
                }
                return
            }
            finish(.success((200, Self.fontAttachmentBytes, "application/x-truetype-font")))
            return
        }

        // A download's stream (`JellyfinAPIClient.downloadStreamURL`), held
        // back under `.slowVideoDownload`; answered below as usual otherwise.
        if scenario == .slowVideoDownload, path.hasSuffix("/stream.mp4") {
            // Background queue, never `Thread.sleep` — see the
            // `.slowLogoImage` branch above for what blocking here costs.
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowVideoDownloadDelay) {
                let video = Self.syntheticMP4(durationSeconds: Self.runtimeSeconds(forVideoPath: path))
                // Same content type as the instant path below, so the timing is
                // the only thing this scenario changes.
                self.finish(.success((200, video, "application/json")))
            }
            return
        }

        // Held back under `.slowPlaybackInfo`; answered below as usual otherwise.
        if scenario == .slowPlaybackInfo, path.hasSuffix("/PlaybackInfo") {
            // Background queue, never `Thread.sleep` — see the
            // `.slowLogoImage` branch above for what blocking here costs.
            let request = request
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowPlaybackInfoDelay) {
                do {
                    self.finish(.success((200, try Self.body(forPath: path, query: query, request: request), "application/json")))
                } catch {
                    self.finish(.failure(error))
                }
            }
            return
        }

        // Held back under `.slowPublicUsers`, `.slowBoxSet` and `.slowItems`, the same way.
        if scenario == .slowPublicUsers, path.hasSuffix("/Users/Public") {
            let request = request
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowPublicUsersDelay) {
                do {
                    self.finish(.success((200, try Self.body(forPath: path, query: query, request: request), "application/json")))
                } catch {
                    self.finish(.failure(error))
                }
            }
            return
        }
        if scenario == .revokedSessions, path.hasSuffix("/Users/AuthenticateByName") || path.hasSuffix("/Users/Me") {
            finish(.success((401, Data("{}".utf8), "application/json")))
            return
        }
        if scenario == .slowSignIn, path.hasSuffix("/Users/AuthenticateByName") || path.hasSuffix("/Users/Me") {
            let request = request
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowSignInDelay) {
                do {
                    self.finish(.success((200, try Self.body(forPath: path, query: query, request: request), "application/json")))
                } catch {
                    self.finish(.failure(error))
                }
            }
            return
        }
        if (scenario == .slowBoxSet && url.absoluteString.contains(UITestFixtureIdentity.boxSetID))
            || (scenario == .slowItems && (path.contains("/Items") || path.contains("/Shows/"))) {
            let request = request
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.slowBoxSetDelay) {
                do {
                    self.finish(.success((200, try Self.body(forPath: path, query: query, request: request), "application/json")))
                } catch {
                    self.finish(.failure(error))
                }
            }
            return
        }

        if path.contains("/QuickConnect/") {
            finish(.success(Self.quickConnectResponse(scenario: scenario, path: path, query: query)))
            return
        }

        // Remembered, then answered as before by the routes below.
        if path.contains("/PlayedItems/"), let itemID = path.split(separator: "/").last.map(String.init) {
            if request.httpMethod == "POST" { Self.setWatched(true, itemID: itemID) }
            if request.httpMethod == "DELETE" { Self.setWatched(false, itemID: itemID) }
        }

        if scenario == .failingHome, path.hasSuffix("/Items"),
           URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(where: { $0.name.caseInsensitiveCompare("SortBy") == .orderedSame && $0.value == "Random" }) == true {
            finish(.success((500, Data("{}".utf8), "application/json")))
            return
        }

        if scenario == .failingPlayerEpisodes, path.hasSuffix("/Episodes"),
           URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(where: { $0.name.caseInsensitiveCompare("SeasonId") == .orderedSame }) != true {
            finish(.success((500, Data("{}".utf8), "application/json")))
            return
        }

        if scenario == .failingLibrary, path.hasSuffix("/Items"),
           URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(where: { $0.name.caseInsensitiveCompare("ParentId") == .orderedSame && $0.value == UITestFixtureIdentity.moviesLibraryID }) == true {
            finish(.success((500, Data("{}".utf8), "application/json")))
            return
        }

        if let failure = Self.scenarioFailure(scenario: scenario, path: path) {
            finish(.success((failure, Data("{}".utf8), "application/json")))
            return
        }

        // Scenario-independent: a mistyped-password journey shouldn't need an
        // error scenario switched on. Kept out of `scenarioFailure`, which gates
        // paths rather than bodies — this is the one request the stub must look
        // inside to answer.
        if path.hasSuffix("/Users/AuthenticateByName"), !Self.suppliesTheFixturePassword(request) {
            finish(.success((401, Data("{}".utf8), "application/json")))
            return
        }

        // Matched on method as well as path: `DELETE /Items/{id}` would
        // otherwise fall through to the item lookup below and answer a deletion
        // with a JSON item body.
        if request.httpMethod == "DELETE", let itemID = Self.deletedItemID(forPath: path) {
            // Refuses with Jellyfin's own 401 rather than a 403, as the real
            // server does (see `JellyfinAPIClient.deleteItem`).
            // A season with no folder can't be deleted as a unit, by anyone:
            // Jellyfin's `CanDelete()` is `IsFileProtocol`.
            let isFolderlessSeason = scenario == .folderlessSeasons
                && UITestFixtureLibrary.seasons.contains { $0.id == itemID }
            guard scenario != .noDeletePermission, !isFolderlessSeason else {
                finish(.success((401, Data("{}".utf8), "application/json")))
                return
            }
            if scenario == .watchedEpisodesPartialFailure,
               itemID == UITestFixtureIdentity.episodeID(season: 1, episode: 3) {
                finish(.success((500, Data("{}".utf8), "application/json")))
                return
            }
            Self.recordDeletion(of: itemID)
            finish(.success((204, Data(), "application/json")))
            return
        }

        // Also method-sensitive: `body(forPath:)` ignores the method, so
        // `DELETE /Playlists/{id}/Items` would fall into the GET case and answer
        // a removal with the unmodified member list.
        if request.httpMethod == "DELETE", path.contains("/Playlists/"), path.hasSuffix("/Items") {
            // Jellyfin reports a playlist-edit refusal as a clean 403, unlike
            // whole-item deletion's 401 above.
            guard scenario != .noPlaylistEditPermission else {
                finish(.success((403, Data("{}".utf8), "application/json")))
                return
            }
            let entryIDs = (query.first { $0.name == "entryIds" }?.value ?? "")
                .split(separator: ",").map(String.init)
            Self.recordPlaylistRemoval(of: entryIDs)
            finish(.success((204, Data(), "application/json")))
            return
        }

        // Method-sensitive for the same reason as removal:
        // `POST /Playlists/{id}/Items` shares its path with the listing GET.
        if request.httpMethod == "POST", path.contains("/Playlists/"), path.hasSuffix("/Items") {
            guard scenario != .noPlaylistEditPermission else {
                finish(.success((403, Data("{}".utf8), "application/json")))
                return
            }
            let playlistID = path
                .replacingOccurrences(of: "/Playlists/", with: "")
                .replacingOccurrences(of: "/Items", with: "")
            let itemIDs = (query.first { $0.name == "ids" }?.value ?? "")
                .split(separator: ",").map(String.init)
            Self.recordPlaylistAddition(of: itemIDs, to: playlistID)
            finish(.success((204, Data(), "application/json")))
            return
        }

        // The guest signs in as the guest: a second account, so journeys can
        // tell two remembered accounts apart. Here because `body(forPath:)`
        // has no request body to read the username from.
        if path.hasSuffix("/Users/AuthenticateByName"),
           let sent = Self.requestBody(of: request).flatMap({ try? JellyfinJSON.decoder.decode(AuthenticateByNameRequest.self, from: $0) }),
           sent.username == UITestFixtureIdentity.passwordlessUsername,
           let data = try? Self.encode(UITestFixtureLibrary.guestAuthenticationResult) {
            finish(.success((200, data, "application/json")))
            return
        }

        // `POST /Playlists`. Handled here rather than in `body(forPath:)`, whose
        // `default:` arm answers an unmatched POST with empty `Data()` the app
        // can't decode as a `PlaylistCreationResult`, and which has no access to
        // the request body this needs.
        //
        // Not gated on `.noPlaylistEditPermission`: creating a playlist needs no
        // permission on a real server either, which is what that scenario
        // asserts.
        if request.httpMethod == "POST", path == "/Playlists" {
            do {
                let created = Self.recordPlaylistCreation(from: request)
                finish(.success((200, try Self.encode(PlaylistCreationResult(id: created.id)), "application/json")))
            } catch {
                finish(.failure(error))
            }
            return
        }

        // An item deleted since it was listed, answered as a proxy in front of
        // Jellyfin can: a 404 with an HTML page, which must never be shown.
        if path.contains("/Items/\(UITestFixtureIdentity.missingItemID)") {
            finish(.success((404, Data("<html><body><h1>404 Not Found</h1></body></html>".utf8), "text/html")))
            return
        }

        // Needs Jellyfin's 404 "permissions not found" for a refusal, which
        // `body(forPath:)` can't express — every route there answers 200.
        if path.contains("/Playlists/"), path.contains("/Users/") {
            let playlistID = path
                .replacingOccurrences(of: "/Playlists/", with: "")
                .components(separatedBy: "/Users/").first ?? ""
            // Refused even in `.standard`: the one playlist this user neither
            // owns nor is shared on, so the picker filtering it out is a real
            // assertion about `editablePlaylists` rather than a no-op.
            let isReadOnly = playlistID == UITestFixtureIdentity.readOnlyPlaylistID
            guard scenario != .noPlaylistEditPermission, !isReadOnly else {
                finish(.success((404, Data("{}".utf8), "application/json")))
                return
            }
            do {
                let permissions = PlaylistUserPermissions(userId: UITestConfiguration.stubUserID, canEdit: true)
                finish(.success((200, try Self.encode(permissions), "application/json")))
            } catch {
                finish(.failure(error))
            }
            return
        }

        do {
            let body = try Self.body(forPath: path, query: query, request: request)
            finish(.success((200, body, "application/json")))
        } catch {
            finish(.failure(error))
        }
    }

    override func stopLoading() {}

    // MARK: - Scenario gating

    /// Endpoints that keep working in an error scenario, so a test reaches a
    /// signed-in error state instead of being stranded on the login screen.
    private static func isInfrastructurePath(_ path: String) -> Bool {
        path.hasSuffix("/System/Info/Public")
            || path.hasSuffix("/health")
            || path.hasSuffix("/Users/AuthenticateByName")
            || path.hasSuffix("/Users/AuthenticateWithQuickConnect")
            || path.hasSuffix("/Users/Me")
            || path.hasSuffix("/Users/Public")
            || path.hasSuffix("/Branding/Configuration")
    }

    /// Paths already served a 401 this process, so `.unauthorized` fails each
    /// endpoint once and then succeeds — what
    /// `JellyfinAPIClient.sendRaw`'s silent re-authentication recovers from.
    /// Failing forever would test a permanent outage instead.
    ///
    /// `nonisolated(unsafe)`: `URLProtocol` instances load on URLSession's
    /// queues, so `lock` guards this rather than isolation.
    nonisolated(unsafe) private static var challengedPaths: Set<String> = []
    /// When `.librariesFailAtFirst` first saw `/Views`.
    nonisolated(unsafe) private static var firstViewsRequest: Date?
    private static let lock = NSLock()

    /// Items deleted during this app session.
    ///
    /// The fixture library is otherwise immutable, which suits every read-only
    /// journey, but a deletion test needs the item gone afterwards. Kept minimal
    /// — a set of ids filtered out of every later response, not a mutable copy
    /// of the catalogue — and process-lifetime, so each test's fresh launch
    /// starts clean with no explicit reset.
    nonisolated(unsafe) private static var deletedItemIDs: Set<String> = []

    /// Watched states changed during this app session, by item id: the same
    /// minimal shape as `deletedItemIDs`. Without it a grid that reloads
    /// after its detail page marked a title watched got the fixture's state
    /// back, and the Apple TV journey for that had nothing to see.
    nonisolated(unsafe) private static var watchedOverrides: [String: Bool] = [:]

    /// Also `UITestHarness`'s, for `-UITestWatchedWhileAway`.
    static func setWatched(_ watched: Bool, itemID: String) {
        lock.lock()
        defer { lock.unlock() }
        watchedOverrides[itemID] = watched
    }

    private static func watchedOverride(_ itemID: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return watchedOverrides[itemID]
    }

    /// The item id in a `DELETE /Items/{id}`, or `nil` off that route. Matched
    /// precisely so `/Users/{id}/Items/{id}` can't be mistaken for it.
    private static func deletedItemID(forPath path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count == 2, components[0] == "Items" else { return nil }
        return String(components[1])
    }

    private static func recordDeletion(of itemID: String) {
        lock.lock()
        defer { lock.unlock() }
        deletedItemIDs.insert(itemID)
        // Deleting a season or show takes its episodes with it, as the real
        // server does; otherwise a "show is now empty" journey still sees them.
        for episode in UITestFixtureLibrary.episodes
        where episode.seasonId == itemID || episode.seriesId == itemID {
            deletedItemIDs.insert(episode.id)
        }
        for season in UITestFixtureLibrary.seasons where season.seriesId == itemID {
            deletedItemIDs.insert(season.id)
        }
    }

    private static func isDeleted(_ itemID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return deletedItemIDs.contains(itemID)
    }

    /// Playlist entries — `playlistItemId`, not the underlying item's `id` —
    /// removed this session. Same shape as `deletedItemIDs`, kept separate
    /// because removing a playlist entry must not make that item disappear from
    /// a library grid or another playlist it belongs to.
    nonisolated(unsafe) private static var removedPlaylistEntryIDs: Set<String> = []

    private static func recordPlaylistRemoval(of entryIDs: [String]) {
        lock.lock()
        defer { lock.unlock() }
        removedPlaylistEntryIDs.formUnion(entryIDs)
    }

    private static func isPlaylistEntryRemoved(_ entryID: String?) -> Bool {
        guard let entryID else { return false }
        lock.lock()
        defer { lock.unlock() }
        return removedPlaylistEntryIDs.contains(entryID)
    }

    /// Items added to a playlist this session, keyed by playlist id. Read back
    /// at the same `/Playlists/{id}/Items` GET route as
    /// `removedPlaylistEntryIDs`, so a journey can add a movie and then open the
    /// playlist and see it.
    nonisolated(unsafe) private static var playlistAdditions: [String: [String]] = [:]

    private static func recordPlaylistAddition(of itemIDs: [String], to playlistID: String) {
        lock.lock()
        defer { lock.unlock() }
        playlistAdditions[playlistID, default: []].append(contentsOf: itemIDs)
    }

    /// The extra members a playlist has picked up, resolved back into real
    /// fixture items and stamped with a `playlistItemId` of their own —
    /// without which `PlaylistItemList`'s `ForEach(items, id: \.playlistItemID)`
    /// would key every added row on `nil`.
    ///
    /// A Series or Season id expands into its episodes here, mirroring what
    /// the real server does with a folder-shaped item (see
    /// `JellyfinAPIClient.addItemsToPlaylist`) — otherwise "add the whole
    /// show" would show up as a single un-openable series row.
    private static func addedMembers(forPlaylist playlistID: String) -> [BaseItemDto] {
        lock.lock()
        let addedIDs = playlistAdditions[playlistID] ?? []
        lock.unlock()

        var members: [BaseItemDto] = []
        for itemID in addedIDs {
            guard let item = UITestFixtureLibrary.allItems[itemID] else { continue }
            switch item.type {
            case .series:
                members.append(contentsOf: UITestFixtureLibrary.episodes.filter { $0.seriesId == itemID })
            case .season:
                members.append(contentsOf: UITestFixtureLibrary.episodes.filter { $0.seasonId == itemID })
            default:
                members.append(item)
            }
        }
        for index in members.indices {
            members[index].playlistItemId = UITestFixtureIdentity.addedPlaylistEntryID(
                playlistID: playlistID, index: index + 1
            )
        }
        return members
    }

    /// Playlists created this session, appended to every `Playlist`-typed browse
    /// afterwards so re-opening the picker shows what a create journey made —
    /// the only observable evidence the create reached the server.
    nonisolated(unsafe) private static var createdPlaylists: [BaseItemDto] = []

    @discardableResult
    private static func recordPlaylistCreation(from request: URLRequest) -> BaseItemDto {
        let decoded = requestBody(of: request).flatMap {
            try? JellyfinJSON.decoder.decode(CreatePlaylistRequest.self, from: $0)
        }
        lock.lock()
        let ordinal = createdPlaylists.count + 1
        lock.unlock()

        var playlist = UITestFixtureLibrary.createdPlaylist(
            id: UITestFixtureIdentity.createdPlaylistID(index: ordinal),
            name: decoded?.name ?? "Untitled"
        )
        playlist.childCount = decoded?.ids.count ?? 0

        lock.lock()
        defer { lock.unlock() }
        createdPlaylists.append(playlist)
        // Recorded directly rather than through `recordPlaylistAddition`: the
        // lock is already held, and re-entering it would deadlock.
        playlistAdditions[playlist.id, default: []].append(contentsOf: decoded?.ids ?? [])
        return playlist
    }

    /// The item ids a playlist holds, as `GET /Playlists/{id}` reports them.
    /// Not `addedMembers`' `playlistItemId` entry ids: this is membership, those
    /// are per-row identity within one playlist.
    private static func currentMemberIDs(forPlaylist playlistID: String) -> [String] {
        let seeded = playlistID == UITestFixtureIdentity.playlistID
            ? UITestFixtureLibrary.playlistMembers
            : []
        let members = seeded.filter { !isPlaylistEntryRemoved($0.playlistItemId) }
            + addedMembers(forPlaylist: playlistID)
        return members.map(\.id)
    }

    private static func createdPlaylistsOnly() -> [BaseItemDto] {
        lock.lock()
        defer { lock.unlock() }
        return createdPlaylists
    }

    /// Episodes still under a series, which the app's "did that leave the show
    /// empty" check reads back as `RecursiveItemCount`.
    private static func remainingEpisodeCount(seriesID: String) -> Int {
        UITestFixtureLibrary.episodes
            .filter { $0.seriesId == seriesID && !isDeleted($0.id) }
            .count
    }

    /// Whether the posted password matches the fixture credential, which is all
    /// a bad-credentials journey needs — or is the empty one the passwordless
    /// public user signs in with. An undecodable or absent body counts as not
    /// matching rather than crashing the stub.
    private static func suppliesTheFixturePassword(_ request: URLRequest) -> Bool {
        guard let body = requestBody(of: request),
              let decoded = try? JellyfinJSON.decoder.decode(AuthenticateByNameRequest.self, from: body) else {
            return false
        }
        if decoded.username == UITestFixtureIdentity.passwordlessUsername {
            return decoded.pw.isEmpty
        }
        return decoded.pw == UITestFixtureIdentity.password
    }

    /// `URLRequest.httpBody` is `nil` by the time a request reaches
    /// `URLProtocol`: `URLSession` converts even a small directly-set body into
    /// `httpBodyStream` first. This reads that stream, the only place the bytes
    /// still exist.
    private static func requestBody(of request: URLRequest) -> Data? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private static func scenarioFailure(scenario: UITestScenario, path: String) -> Int? {
        guard !isInfrastructurePath(path) else { return nil }
        switch scenario {
        // `.noDeletePermission` fails nothing wholesale: the standard catalogue
        // with `canDelete` cleared, and only `DELETE` refused in `startLoading`,
        // which has the method.
        case .standard, .emptyLibrary, .offline, .noDeletePermission, .folderlessSeasons, .watchedEpisodes,
             .watchedEpisodesPartialFailure, .multipleVersions, .noPlaylistEditPermission,
             .slowLogoImage, .slowSubtitleFonts, .showWithoutEpisodes, .customHTTPPort,
             .quickConnectDisabled, .quickConnectExpiring, .quickConnectPending, .hiddenUsers, .slowScan,
             .slowVideoDownload, .slowPlaybackInfo, .slowBoxSet, .emptyBoxSet, .slowItems, .manyLibraries, .manyUsers,
             .slowPublicUsers, .slowSignIn, .revokedSessions, .showTrailers, .showInCollection, .failingPlayerEpisodes:
            return nil
        case .largeCast, .noBackdrop, .missingTileArtwork, .manyGenres, .failingLibrary, .failingHome, .thinDynamicRails, .decadeRails, .skipIntro, .earlyCredits,
             .audioOffsetUnavailable, .transcode, .rebuffering, .slowSeek, .introBeforeResume,
             .reconnecting, .pictureInPicture, .scrubThumbnails, .anamorphicVideo,
             .selfSignedCertificate, .nameMismatchCertificate, .changedCertificate, .untrustedCertificate,
             .certificateChangesMidSession, .lapsedNameCertificate:
            return nil
        case .failingDetail:
            return path.hasSuffix("/Items/\(UITestFixtureIdentity.movieID(3))") ? 500 : nil
        case .librariesFailAtFirst:
            guard path.hasSuffix("/Views") else { return nil }
            lock.lock()
            defer { lock.unlock() }
            let first = firstViewsRequest ?? Date()
            firstViewsRequest = first
            return Date().timeIntervalSince(first) < 5 ? 500 : nil
        case .serverError:
            return 500
        case .unauthorized:
            lock.lock()
            defer { lock.unlock() }
            guard !challengedPaths.contains(path) else { return nil }
            challengedPaths.insert(path)
            return 401
        }
    }

    // MARK: - Quick Connect

    /// Codes issued this process, so `.quickConnectExpiring` can expire only
    /// the first one. Guarded by `lock`, like `challengedPaths`.
    nonisolated(unsafe) private static var quickConnectCodesIssued = 0

    /// Every code is approved by its first poll — as if the user typed it on
    /// another device during the app's 5s poll interval — except the first
    /// code under `.quickConnectExpiring`, which is already gone, and every
    /// code under `.quickConnectPending`, which never is.
    private static func quickConnectResponse(
        scenario: UITestScenario,
        path: String,
        query: [URLQueryItem]
    ) -> (Int, Data, String) {
        func json(_ value: some Encodable) -> (Int, Data, String) {
            ((try? encode(value)).map { (200, $0, "application/json") }) ?? (500, Data(), "application/json")
        }

        switch true {
        case path.hasSuffix("/QuickConnect/Enabled"):
            return json(scenario != .quickConnectDisabled)

        case path.hasSuffix("/QuickConnect/Initiate"):
            lock.lock()
            quickConnectCodesIssued += 1
            let number = quickConnectCodesIssued
            lock.unlock()
            return json(QuickConnectResult(
                secret: "uitest-quick-connect-secret-\(number)",
                code: UITestFixtureIdentity.quickConnectCode(number),
                authenticated: false
            ))

        case path.hasSuffix("/QuickConnect/Connect"):
            guard let secret = query.first(where: { $0.name == "secret" })?.value,
                  let number = Int(secret.split(separator: "-").last ?? "") else {
                return (404, Data("\"Unknown secret\"".utf8), "application/json")
            }
            if scenario == .quickConnectExpiring, number == 1 {
                return (404, Data("\"Unknown secret\"".utf8), "application/json")
            }
            return json(QuickConnectResult(
                secret: secret,
                code: UITestFixtureIdentity.quickConnectCode(number),
                authenticated: scenario != .quickConnectPending
            ))

        case path.hasSuffix("/QuickConnect/Authorize"):
            // With Quick Connect off, Jellyfin refuses with 401 before it
            // looks at the code.
            guard scenario != .quickConnectDisabled else {
                return (401, Data("\"Quick connect is disabled\"".utf8), "application/json")
            }
            switch query.first(where: { $0.name == "code" })?.value {
            case UITestFixtureIdentity.quickConnectApprovableCode:
                return json(true)
            case UITestFixtureIdentity.quickConnectUsedCode:
                return (500, Data("Error processing request.".utf8), "text/plain")
            default:
                return (404, Data("Error processing request.".utf8), "text/plain")
            }

        default:
            return (404, Data(), "application/json")
        }
    }

    // MARK: - Routing

    private struct UnroutedPath: Error { let path: String }

    private static func body(forPath path: String, query: [URLQueryItem], request: URLRequest) throws -> Data {
        let library = UITestFixtureLibrary.self

        switch true {
        case path.hasSuffix("/System/Info/Public"):
            return try encode(library.publicSystemInfo)

        case path.hasSuffix("/health"):
            return Data("Healthy".utf8)

        case path.hasSuffix("/Users/AuthenticateByName"),
             path.hasSuffix("/Users/AuthenticateWithQuickConnect"):
            return try encode(library.authenticationResult)

        case path.hasSuffix("/Users/Me"):
            return try encode(library.user)

        case path.hasSuffix("/Users/Public"):
            switch UITestConfiguration.scenario {
            case .hiddenUsers: return try encode([UserDto]())
            case .manyUsers: return try encode(library.manyPublicUsers)
            default: return try encode(library.publicUsers)
            }

        case path.hasSuffix("/Branding/Configuration"):
            return try encode(library.brandingConfiguration)

        case path.hasSuffix("/Views"):
            let views = UITestConfiguration.scenario == .manyLibraries ? library.manyLibraries : library.libraries
            return try encode(result(scoped(views)))

        case path.hasSuffix("/Items/Latest"):
            // The one endpoint returning a bare array, not a query result.
            return try encode(scoped(Array(library.movies.prefix(8))))

        case path.hasSuffix("/Items/Resume"):
            let resumable = library.movies.filter { ($0.userData?.playbackPositionTicks ?? 0) > 0 }
                + library.episodes.filter { ($0.userData?.playbackPositionTicks ?? 0) > 0 }
            return try encode(result(scoped(resumable)))

        case path.hasSuffix("/Shows/NextUp"):
            guard UITestConfiguration.scenario != .showWithoutEpisodes else { return try encode(result([])) }
            // `CanDelete` only when `Fields` names it, as Jellyfin does: a
            // show page offers this episode for deletion on it.
            let fields = query.first { $0.name.caseInsensitiveCompare("Fields") == .orderedSame }?.value ?? ""
            var nextUp = scoped([library.episodes[1]])
            if !fields.contains("CanDelete") { nextUp = nextUp.map { var episode = $0; episode.canDelete = nil; return episode } }
            return try encode(result(nextUp))

        case path.hasSuffix("/Seasons"):
            // Jellyfin leaves both `nil` unless `Fields` names them, and this
            // is the route a show page's Season delete row reads them from;
            // served regardless, the stub hid that the app never asked.
            let fields = query.first { $0.name.caseInsensitiveCompare("Fields") == .orderedSame }?.value ?? ""
            let seasons = scoped(library.seasons).map { season in
                var season = season
                if UITestConfiguration.scenario == .folderlessSeasons {
                    season.locationType = "Virtual"
                    season.canDelete = false
                }
                if !fields.contains("CanDelete") { season.canDelete = nil }
                if !fields.contains("RecursiveItemCount") { season.recursiveItemCount = nil }
                return season
            }
            return try encode(result(seasons))

        case path.hasSuffix("/Episodes"):
            guard UITestConfiguration.scenario != .showWithoutEpisodes else { return try encode(result([])) }
            let seasonID = query.first(where: { $0.name.caseInsensitiveCompare("SeasonId") == .orderedSame })?.value
            let episodes = seasonID.map { id in library.episodes.filter { $0.seasonId == id } } ?? library.episodes
            return try encode(result(scoped(episodes)))

        case path.hasSuffix("/Genres") && UITestConfiguration.scenario == .thinDynamicRails:
            let forMovies = query.contains { $0.name == "IncludeItemTypes" && ($0.value ?? "").contains("Movie") }
            return try encode(result(forMovies ? named(["Drama"]) : []))

        case path.hasSuffix("/Studios") && UITestConfiguration.scenario == .thinDynamicRails:
            return try encode(result([]))

        case path.hasSuffix("/Persons") && UITestConfiguration.scenario == .thinDynamicRails:
            return try encode(result(named(Set((1...100).map { "Nobody \($0)" }))))

        case (path.hasSuffix("/Genres") || path.hasSuffix("/Studios") || path.hasSuffix("/Persons"))
            && UITestConfiguration.scenario == .decadeRails:
            return try encode(result([]))

        // A year's `Name`, as Jellyfin answers; nothing under `thinDynamicRails`,
        // whose journey expects its one Drama rail alone.
        case path.hasSuffix("/Years"):
            guard UITestConfiguration.scenario != .thinDynamicRails else { return try encode(result([])) }
            let forMovies = query.contains { $0.name == "IncludeItemTypes" && ($0.value ?? "").contains("Movie") }
            let titles = forMovies ? library.movies : [library.series]
            return try encode(result(scoped(named(Set(titles.compactMap { $0.productionYear.map(String.init) })))))

        case path.hasSuffix("/Genres"):
            return try encode(result(scoped(named(Set(library.movies.compactMap { $0.genres?.first })))))

        case path.hasSuffix("/Studios"):
            return try encode(result(scoped(named(Set(library.movies.compactMap { $0.studios?.first?.name })))))

        case path.hasSuffix("/Persons"):
            let people = Set(library.movies.flatMap { $0.people ?? [] }.map(\.name))
            return try encode(result(scoped(named(people))))

        case path.hasSuffix("/Similar"):
            return try encode(result(scoped(Array(library.movies.dropFirst().prefix(6)))))

        case path.hasSuffix("/Search/Hints"):
            let term = query.first(where: { $0.name.caseInsensitiveCompare("SearchTerm") == .orderedSame })?.value ?? ""
            return try encode(searchHints(term: term))

        // `GET /Playlists/{id}`, which the picker reads to grey out playlists
        // already holding the target. Matched before the `/Items` case below to
        // keep the two visibly distinct rather than relying on its suffix check.
        case path.hasPrefix("/Playlists/") && !path.contains("/Items") && !path.contains("/Users"):
            let playlistID = String(path.dropFirst("/Playlists/".count))
            return try encode(PlaylistDto(itemIds: currentMemberIDs(forPlaylist: playlistID)))

        case path.contains("/Playlists/") && path.hasSuffix("/Items"):
            let playlistID = path
                .replacingOccurrences(of: "/Playlists/", with: "")
                .replacingOccurrences(of: "/Items", with: "")
            // Only one fixture playlist ships with members; every other starts
            // empty and gains whatever an add journey put in it.
            let seeded = playlistID == UITestFixtureIdentity.playlistID ? library.playlistMembers : []
            let members = (seeded + addedMembers(forPlaylist: playlistID))
                .filter { !isPlaylistEntryRemoved($0.playlistItemId) }
            return try encode(result(scoped(members)))

        case path.contains("/MediaSegments"):
            // Decoded as a query result, not a bare array.
            let itemID = path.components(separatedBy: "/MediaSegments/").last ?? ""
            let segments = mediaSegments(forItem: itemID)
            return try encode(MediaSegmentDtoQueryResult(items: segments, totalRecordCount: segments.count))

        case path.hasSuffix("/Sessions"):
            return try encode([SessionInfoDto]())

        // Media bytes: a download's stream and the player's side-loaded
        // subtitles.
        //
        // Subtitles are matched FIRST. Their URL is a `/Videos/...` one too
        // (`JellyfinAPIClient.subtitleURL` builds
        // `/Videos/{item}/{source}/Subtitles/{index}/Stream.{ext}`), so a
        // `/Videos/` case ahead of these would answer every subtitle request
        // with a synthetic MP4 — which a download happily writes to disk, and
        // which the styled-ASS path can only read as "this track has no
        // script".
        //
        // An authored-ASS request gets a real script: `ASSSubtitleRenderSession`
        // hands it straight to libass, and arbitrary bytes parse to zero events
        // — indistinguishable from the feature being broken.
        case path.contains("/Subtitles/") && (path.hasSuffix(".ass") || path.hasSuffix(".ssa")):
            return Data(Self.assScript.utf8)

        case path.contains("/Subtitles/"):
            return Data(repeating: 0, count: 4096)

        // Video must be a parseable MP4:
        // `DownloadManager.validationFailureReason` opens every finished
        // download with `AVURLAsset` and rejects one whose duration won't load.
        // Arbitrary bytes fail that and land in `.failed` — correct behaviour,
        // but it makes a completed download untestable. Playback never reaches
        // here, since the fake engine never opens its URL.
        // Before the video route, which shares its prefix.
        case path.contains("/Trickplay/"):
            return UITestTrickplay.sheetJPEG

        case path.contains("/Videos/"):
            return syntheticMP4(durationSeconds: runtimeSeconds(forVideoPath: path))

        case path.hasSuffix("/LocalTrailers"):
            return try encode(localTrailers(forPath: path))

        case path.hasSuffix("/PlaybackInfo"):
            return try encode(playbackInfo(
                forPath: path,
                mediaSourceID: requestedMediaSourceID(query: query, request: request),
                scenario: UITestConfiguration.scenario
            ))

        // A single item. Checked before the collection route, which shares its
        // prefix.
        case path.contains("/Users/") && path.contains("/Items/") && !path.hasSuffix("/Items"):
            let itemID = path.components(separatedBy: "/Items/").last?
                .components(separatedBy: "/").first ?? ""
            guard let item = library.allItems[itemID], !isDeleted(itemID) else {
                throw UnroutedPath(path: path)
            }
            var resolved = applyDeletePermission(item)
            if UITestConfiguration.scenario == .largeCast, resolved.type == .movie {
                resolved.people = (1...10).map { number in
                    BaseItemPerson(id: "person-extra-\(number)", name: "Person \(number)", role: "Character \(number)", type: "Actor", primaryImageTag: nil)
                }
            }
            if UITestConfiguration.scenario == .noBackdrop {
                resolved.backdropImageTags = nil
                resolved.parentBackdropImageTags = nil
            }
            // The count `AssetDetailViewModel.resolveDeletionOutcome(for:)`
            // re-reads after a deletion. Computed live rather than baked into
            // the fixture, so it falls as episodes are deleted.
            if resolved.type == .series {
                resolved.recursiveItemCount = remainingEpisodeCount(seriesID: itemID)
            }
            if UITestConfiguration.scenario == .scrubThumbnails,
               let source = resolved.mediaSources?.first?.id,
               (query.first { $0.name.caseInsensitiveCompare("Fields") == .orderedSame }?.value ?? "").contains("Trickplay") {
                resolved.trickplay = [source: [String(UITestTrickplay.info.width): UITestTrickplay.info]]
            }
            return try encode(resolved)

        case path.hasSuffix("/Items"):
            return try encode(result(items(matching: query)))

        default:
            // Writes: favourite, watched, progress, session lifecycle. The app
            // decodes no body back, so an empty 200 is the whole contract.
            //
            // Must stay after the routing above. Short-circuiting every POST
            // here swallows `/Users/AuthenticateByName`, whose response the app
            // does decode, and every test then fails far downstream at "Home has
            // no content" with sign-in appearing to have worked.
            if request.httpMethod == "POST" || request.httpMethod == "DELETE" {
                return Data()
            }
            throw UnroutedPath(path: path)
        }
    }

    // MARK: - `/Users/{id}/Items` query engine

    /// Applies the subset of Jellyfin's `/Items` query the app sends. Filtering
    /// here rather than returning the full catalogue is what makes
    /// `CollectionGridView`'s server-side sort and library-scoped grids assert
    /// anything real.
    static func items(matching query: [URLQueryItem]) -> [BaseItemDto] {
        func value(_ name: String) -> String? {
            query.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        func list(_ name: String, separator: Character) -> [String] {
            value(name)?.split(separator: separator).map(String.init) ?? []
        }

        // A created playlist is browsable immediately, as on a real server,
        // which is what lets a journey re-open the picker and see it.
        var items = UITestFixtureLibrary.browsableItems + createdPlaylistsOnly()

        if let parentID = value("ParentId") {
            items = items.filter { belongs($0, toLibrary: parentID) }
        }

        let includeTypes = Set(list("IncludeItemTypes", separator: ","))
        if !includeTypes.isEmpty {
            items = items.filter { includeTypes.contains($0.type.rawValue) }
        }

        let excludeTypes = Set(list("ExcludeItemTypes", separator: ","))
        if !excludeTypes.isEmpty {
            items = items.filter { !excludeTypes.contains($0.type.rawValue) }
        }

        let genres = Set(list("Genres", separator: "|"))
        if !genres.isEmpty {
            items = items.filter { !genres.isDisjoint(with: Set($0.genres ?? [])) }
        }

        let studios = Set(list("Studios", separator: "|"))
        if !studios.isEmpty {
            items = items.filter { !studios.isDisjoint(with: Set(($0.studios ?? []).map(\.name))) }
        }

        let years = Set(list("Years", separator: ",").compactMap { Int($0) })
        if !years.isEmpty {
            items = items.filter { $0.productionYear.map(years.contains) ?? false }
        }

        for filter in list("Filters", separator: ",") {
            switch filter {
            case "IsPlayed":     items = items.filter { $0.userData?.played == true }
            case "IsUnplayed":   items = items.filter { $0.userData?.played != true }
            case "IsFavorite":   items = items.filter { $0.userData?.isFavorite == true }
            default:             break
            }
        }

        if let person = value("Person") {
            items = items.filter { ($0.people ?? []).contains { $0.name == person } }
        }

        // Any credit, as Jellyfin's `PersonIds` (#18).
        let personIDs = Set(list("PersonIds", separator: ","))
        if !personIDs.isEmpty {
            items = items.filter { ($0.people ?? []).contains { personIDs.contains($0.id) } }
        }

        let ids = Set(list("Ids", separator: ","))
        if !ids.isEmpty {
            items = items.filter { ids.contains($0.id) }
        }

        if let term = value("SearchTerm"), !term.isEmpty {
            items = items.filter { $0.name.localizedCaseInsensitiveContains(term) }
        }

        items = sorted(items, by: value("SortBy") ?? "SortName", ascending: value("SortOrder") != "Descending")

        if let limit = value("Limit").flatMap(Int.init) {
            items = Array(items.prefix(limit))
        }

        return scoped(items)
    }

    private static func belongs(_ item: BaseItemDto, toLibrary parentID: String) -> Bool {
        switch parentID {
        case UITestFixtureLibrary.moviesLibraryID:
            return item.type == .movie
        case UITestFixtureLibrary.showsLibraryID:
            return item.type == .series || item.type == .season || item.type == .episode
        case UITestFixtureLibrary.boxSetsLibraryID:
            return item.type == .boxSet
        case UITestFixtureLibrary.playlistsLibraryID:
            return item.type == .playlist
        case UITestFixtureLibrary.boxSetID:
            // `.emptyBoxSet`: the set lists nothing.
            return UITestConfiguration.scenario != .emptyBoxSet
                && UITestFixtureLibrary.boxSetMembers.contains { $0.id == item.id }
        case UITestFixtureLibrary.seriesID:
            return item.seriesId == UITestFixtureLibrary.seriesID
        default:
            // An unrecognised parent is a season, a playlist, or something the
            // app invented. Match on parentage rather than dropping everything,
            // which would read as an empty library.
            return item.seasonId == parentID
        }
    }

    private static func sorted(_ items: [BaseItemDto], by field: String, ascending: Bool) -> [BaseItemDto] {
        let ordered: [BaseItemDto]
        switch field {
        case "Random":
            // Seeded, not random: the dice button's test checks the routing, and
            // needs the same item every run.
            ordered = items.sorted { $0.id > $1.id }
        case "ProductionYear", "PremiereDate":
            ordered = items.sorted { ($0.productionYear ?? 0, $0.name) < ($1.productionYear ?? 0, $1.name) }
        case "CommunityRating":
            ordered = items.sorted { ($0.communityRating ?? 0, $0.name) < ($1.communityRating ?? 0, $1.name) }
        case "Runtime":
            ordered = items.sorted { ($0.runTimeTicks ?? 0, $0.name) < ($1.runTimeTicks ?? 0, $1.name) }
        case "DateCreated", "DateLastContentAdded", "DatePlayed":
            ordered = items.sorted { $0.id < $1.id }
        default:
            ordered = items.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        }
        return ascending ? ordered : ordered.reversed()
    }

    // MARK: - Response shaping

    /// `.emptyLibrary` empties every collection at the last moment, so each
    /// route keeps its real shape and only the contents change.
    ///
    /// Anything deleted this session drops out here too: one choke point every
    /// list route passes through, so a deleted item can't reappear in a rail,
    /// grid, season list or search result. `.noDeletePermission` also clears
    /// `canDelete`, making the affordance vanish app-wide.
    private static func scoped(_ items: [BaseItemDto]) -> [BaseItemDto] {
        guard UITestConfiguration.scenario != .emptyLibrary else { return [] }
        return items
            .filter { !isDeleted($0.id) }
            .map(applyDeletePermission)
    }

    /// The fixtures are built deletable, and this takes that away for the
    /// no-permission scenario, so both halves of the gate come from one
    /// catalogue.
    private static func applyDeletePermission(_ item: BaseItemDto) -> BaseItemDto {
        var copy = item
        // Every list and item route maps through here, so a watched change
        // made this session shows wherever the item is next listed.
        if let watched = watchedOverride(item.id) {
            copy.userData?.played = watched
            if watched { copy.userData?.playbackPositionTicks = 0 }
        }
        if UITestConfiguration.scenario == .manyGenres, item.type == .movie {
            copy.genres = (0..<10).map { "Genre \(item.id) \($0)" }
        }
        guard UITestConfiguration.scenario == .noDeletePermission else { return copy }
        copy.canDelete = false
        return copy
    }

    private static func result(_ items: [BaseItemDto]) -> BaseItemDtoQueryResult {
        BaseItemDtoQueryResult(items: items, totalRecordCount: items.count)
    }

    /// `/Genres`, `/Studios`, `/Persons` and `/Years` return `BaseItemDto` values whose
    /// only meaningful field is the name.
    private static func named(_ names: Set<String>) -> [BaseItemDto] {
        names.sorted().map { name in
            BaseItemDto(id: "name-" + name.lowercased().replacingOccurrences(of: " ", with: "-"), name: name, type: .unknown)
        }
    }

    private static func searchHints(term: String) -> SearchHintResult {
        let matches = UITestConfiguration.scenario == .emptyLibrary
            ? []
            : UITestFixtureLibrary.browsableItems.filter { $0.name.localizedCaseInsensitiveContains(term) }
        let hints = matches.map { item in
            SearchHint(
                id: item.id,
                name: item.name,
                type: item.type,
                productionYear: item.productionYear,
                series: item.seriesName,
                indexNumber: item.indexNumber,
                parentIndexNumber: item.parentIndexNumber
            )
        }
        return SearchHintResult(searchHints: hints, totalRecordCount: hints.count)
    }

    /// Segments for the player scenarios; none otherwise.
    private static func mediaSegments(forItem itemID: String) -> [MediaSegmentDto] {
        let ticksPerSecond: Int64 = 10_000_000
        if itemID == UITestConfiguration.earlyCreditsItemID {
            return [MediaSegmentDto(
                id: "outro-\(itemID)", itemId: itemID, type: .outro,
                startTicks: 5 * ticksPerSecond, endTicks: 2880 * ticksPerSecond
            )]
        }
        switch UITestConfiguration.scenario {
        case .skipIntro:
            // Listed twice, the shorter first, as a server with two segment
            // providers does: one Skip must clear both.
            return [
                MediaSegmentDto(id: "intro-short-\(itemID)", itemId: itemID, type: .intro, startTicks: 0, endTicks: 4980 * ticksPerSecond),
                MediaSegmentDto(id: "intro-\(itemID)", itemId: itemID, type: .intro, startTicks: 0, endTicks: 5000 * ticksPerSecond)
            ]
        case .introBeforeResume:
            return [MediaSegmentDto(
                id: "intro-\(itemID)", itemId: itemID, type: .intro, startTicks: 0, endTicks: 60 * ticksPerSecond
            )]
        case .earlyCredits where UITestFixtureLibrary.allItems[itemID]?.type == .episode
            || UITestFixtureLibrary.playlistMembers.contains(where: { $0.id == itemID }):
            return [MediaSegmentDto(
                id: "outro-\(itemID)", itemId: itemID, type: .outro,
                startTicks: 5 * ticksPerSecond, endTicks: 2880 * ticksPerSecond
            )]
        default:
            return []
        }
    }

    /// The `MediaSourceId` a `/PlaybackInfo` request names: in the query, as
    /// Jellyfin reads it, or in the JSON body, where `JellyfinAPIClient` sends
    /// it. Matched case-insensitively on the key, as the server's binding is.
    private static func requestedMediaSourceID(query: [URLQueryItem], request: URLRequest) -> String? {
        if let fromQuery = query.first(where: { $0.name.caseInsensitiveCompare("MediaSourceId") == .orderedSame })?.value {
            return fromQuery
        }
        guard let body = requestBody(of: request),
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return object.first { $0.key.caseInsensitiveCompare("MediaSourceId") == .orderedSame }?.value as? String
    }

    /// Every source of the item, or only the one `mediaSourceID` names, as
    /// Jellyfin's `MediaInfoHelper` answers (id compared case-insensitively).
    static func playbackInfo(
        forPath path: String, mediaSourceID: String?, scenario: UITestScenario
    ) -> PlaybackInfoResponse {
        let itemID = path.components(separatedBy: "/Items/").last?
            .components(separatedBy: "/").first ?? ""
        var sources = UITestFixtureLibrary.allItems[itemID]
            .map { UITestFixtureLibrary.mediaSources(for: $0, scenario: scenario) } ?? []
        if let mediaSourceID {
            sources = sources.filter { $0.id?.caseInsensitiveCompare(mediaSourceID) == .orderedSame }
        }
        return PlaybackInfoResponse(
            mediaSources: sources,
            playSessionId: "uitest-play-session",
            errorCode: nil
        )
    }

    /// `/Items/{id}/LocalTrailers`: the trailer file for its movie and for
    /// Season 1 (whose count says it has one under `.showTrailers`), else none.
    static func localTrailers(forPath path: String) -> [BaseItemDto] {
        let owners = [UITestFixtureIdentity.trailerFileMovieID, "season-1"]
        return owners.contains { path.hasSuffix("/Items/\($0)/LocalTrailers") } ? [UITestFixtureLibrary.trailerFile] : []
    }

    private static func encode(_ value: some Encodable) throws -> Data {
        try JellyfinJSON.encoder.encode(value)
    }

    // MARK: - Synthetic video

    /// The runtime `syntheticMP4(durationSeconds:)` claims for the item a
    /// stream request names, so the file `DownloadManager` validates matches the
    /// runtime recorded at enqueue. Falls back to an hour, long enough that no
    /// fixture's runtime check fails against it by accident.
    private static func runtimeSeconds(forVideoPath path: String) -> Double {
        let itemID = path.components(separatedBy: "/Videos/").last?
            .components(separatedBy: "/").first ?? ""
        guard let ticks = UITestFixtureLibrary.allItems[itemID]?.runTimeTicks else { return 3600 }
        return Double(ticks) / 10_000_000
    }

    /// A structurally valid ~600-byte MP4 declaring `durationSeconds` of video
    /// and holding one byte of media data.
    ///
    /// Hand-assembled rather than written by `AVAssetWriter`, which would have
    /// to encode a real feature-length file to claim that duration.
    ///
    /// The duration must come from the sample table, not `mvhd`: `AVAsset`
    /// derives duration from the longest track, and a track with no samples is
    /// zero-length however long its header claims — a file with the runtime only
    /// in `mvhd`/`tkhd`/`mdhd` loads but reports `duration == 0`. Hence the
    /// single sample with a `stts` delta spanning the whole runtime.
    private static func syntheticMP4(durationSeconds: Double) -> Data {
        let timescale: UInt32 = 600
        let duration = UInt32(durationSeconds * Double(timescale))

        func box(_ type: String, _ payload: Data) -> Data {
            u32(UInt32(8 + payload.count)) + Data(type.utf8) + payload
        }

        let ftyp = box("ftyp", Data("isom".utf8) + u32(512) + Data("isomiso2avc1mp41".utf8))

        var mvhd = Data()
        mvhd += u32(0)                                  // version + flags
        mvhd += u32(0) + u32(0)                         // created, modified
        mvhd += u32(timescale) + u32(duration)
        mvhd += u32(0x0001_0000)                        // rate 1.0
        mvhd += u16(0x0100) + u16(0)                    // volume, reserved
        mvhd += u32(0) + u32(0)                         // reserved
        mvhd += unityMatrix
        mvhd += Data(repeating: 0, count: 24)           // predefined
        mvhd += u32(2)                                  // next track id

        var tkhd = Data()
        tkhd += u32(0x0000_0007)                        // v0, enabled|inMovie|inPreview
        tkhd += u32(0) + u32(0)
        tkhd += u32(1)                                  // track id
        tkhd += u32(0)                                  // reserved
        tkhd += u32(duration)
        tkhd += u32(0) + u32(0)                         // reserved
        tkhd += u16(0) + u16(0)                         // layer, alternate group
        tkhd += u16(0) + u16(0)                         // volume, reserved
        tkhd += unityMatrix
        tkhd += u32(64 << 16) + u32(64 << 16)           // width, height (16.16)

        var mdhd = Data()
        mdhd += u32(0)
        mdhd += u32(0) + u32(0)
        mdhd += u32(timescale) + u32(duration)
        mdhd += u16(0x55C4) + u16(0)                    // language 'und', predefined

        let hdlr = box("hdlr", u32(0) + u32(0) + Data("vide".utf8) + u32(0) + u32(0) + u32(0) + Data([0]))
        let vmhd = box("vmhd", u32(1) + u16(0) + u16(0) + u16(0) + u16(0))
        let dinf = box("dinf", box("dref", u32(0) + u32(1) + box("url ", u32(1))))

        var avc1 = Data()
        avc1 += Data(repeating: 0, count: 6)            // reserved
        avc1 += u16(1)                                  // data reference index
        avc1 += u16(0) + u16(0)                         // predefined, reserved
        avc1 += u32(0) + u32(0) + u32(0)                // predefined
        avc1 += u16(64) + u16(64)                       // width, height
        avc1 += u32(0x0048_0000) + u32(0x0048_0000)     // 72dpi horiz/vert resolution
        avc1 += u32(0)                                  // reserved
        avc1 += u16(1)                                  // frame count
        avc1 += Data(repeating: 0, count: 32)           // compressor name
        avc1 += u16(0x0018) + u16(0xFFFF)               // depth, predefined

        /// `stco`'s chunk offset is absolute within the file, so it isn't known
        /// until `moov`'s size is. Built twice: the offset is a fixed-width
        /// `UInt32`, so the second pass matches the first in size exactly.
        func moov(sampleOffset: UInt32) -> Data {
            let stbl = box("stbl",
                box("stsd", u32(0) + u32(1) + box("avc1", avc1))
                    // One sample, spanning the entire runtime.
                    + box("stts", u32(0) + u32(1) + u32(1) + u32(duration))
                    + box("stsc", u32(0) + u32(1) + u32(1) + u32(1) + u32(1))
                    + box("stsz", u32(0) + u32(0) + u32(1) + u32(1))
                    + box("stco", u32(0) + u32(1) + u32(sampleOffset))
            )
            let mdia = box("mdia", box("mdhd", mdhd) + hdlr + box("minf", vmhd + dinf + stbl))
            let trak = box("trak", box("tkhd", tkhd) + mdia)
            return box("moov", box("mvhd", mvhd) + trak)
        }

        let sampleOffset = UInt32(ftyp.count + moov(sampleOffset: 0).count + 8)
        return ftyp + moov(sampleOffset: sampleOffset) + box("mdat", Data([0]))
    }

    /// The identity transform every MP4 header carries, as 3x3 fixed-point.
    private static let unityMatrix: Data = {
        [0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000]
            .map(u32)
            .reduce(into: Data()) { $0 += $1 }
    }()

    private static func u32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func u16(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    // MARK: - Artwork

    /// How long `.slowLogoImage` holds a `Logo` response, counted from that
    /// request: past `LogoImageView.fallbackRevealDelay` so the reveal is
    /// deterministically observable, but inside `HeroLogoFallbackUITests`'
    /// disappearance budget.
    ///
    /// The window is bounded on one side only, by the watched view itself.
    /// Each request is held from its own start, and `RemoteImageLoader`
    /// neither caches a held logo nor joins one caller to another's request
    /// (`UITestHarness.bypassesImageCache(for:)`), so the view a test watches
    /// makes its own request when it mounts and can't be handed a logo Home
    /// asked for at launch. However slow Home or the navigation is, the
    /// fallback reveals 1s after the watched view mounts and stays up for the
    /// rest of the hold.
    ///
    /// Until 2026-11-03 the clock started at the first request, Home's hero
    /// at launch, so the window was bounded on both sides and depended on
    /// navigation speed: a Duo runner took 25-42s from launch to the detail
    /// page (PR checks run 41442838318, both attempts), the logo was cached
    /// by then, and the fallback never showed.
    ///
    /// What still bounds it: the hold has to outlast the time from the
    /// watched view mounting to the test's first look (the detail page's
    /// `awaitLoaded` and book-spread probe, or the player's `awaitControls`;
    /// ~13s on that same slow runner), and stay under 20s,
    /// `RemoteImageLoader`'s request timeout, past which a held response
    /// times out and retries instead of arriving. 18s keeps the most margin
    /// under that timeout.
    static let slowLogoImageDelay: TimeInterval = 18

    /// How long `.slowSubtitleFonts` holds an attachment response. Far past any
    /// assertion's budget on purpose: the test it exists for asserts that the
    /// styled subtitle is already on screen while this is still outstanding, so
    /// the delay has to be long enough that a build which waited for the fonts
    /// could not pass by happening to finish early.
    static let slowFontAttachmentDelay: TimeInterval = 120

    /// How long `.slowVideoDownload` holds a download's stream: enough to get
    /// from the detail page's Download button to the Downloads tab, short
    /// enough that the row finishing is well inside an assertion's budget.
    static let slowVideoDownloadDelay: TimeInterval = 10

    /// How long `.slowPlaybackInfo` holds `/PlaybackInfo`: far past the Menu
    /// press its journey makes, so the player is certainly still loading.
    static let slowPlaybackInfoDelay: TimeInterval = 30

    /// How long `.slowBoxSet` and `.slowItems` hold their requests: well past the
    /// shell's three-second hold on the sidebar, which is what used to open
    /// it over a page with nothing to focus.
    static let slowBoxSetDelay: TimeInterval = 8

    /// How long `.slowPublicUsers` holds `/Users/Public`: long enough for its
    /// journey to reach Change Server and press it before any user arrives.
    static let slowPublicUsersDelay: TimeInterval = 20

    /// How long `.slowSignIn` holds signing in: past the Apple TV splash's
    /// three-second spinner delay, with time left to see the spinner.
    static let slowSignInDelay: TimeInterval = 8

    /// Stand-in bytes for a font attachment.
    ///
    /// Deliberately not a real face. `CTFontManagerRegisterFontsForURL` refuses
    /// these, which is the same outcome as a container whose fonts the device
    /// can't use — and what the journeys here assert is that the *fetch*
    /// neither blocks nor breaks the subtitle, which a valid font would prove no
    /// better. Registration itself is covered where it can be: on a real device
    /// against a retail MKV (see `CLAUDE.md`'s Subtitles section).
    static let fontAttachmentBytes = Data("uitest-font-attachment".utf8)

    /// One flat-colour PNG standing in for every poster, backdrop, logo and cast
    /// photo. Generated rather than bundled, so no harness resource ships in
    /// Release.
    private static let placeholderPNG: Data = {
        let size = CGSize(width: 8, height: 12)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor(red: 0.16, green: 0.14, blue: 0.24, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.pngData() ?? Data()
    }()

    /// A fully transparent picture, served for every user's profile image.
    private static let transparentPNG: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { _ in }
        return image.pngData() ?? Data()
    }()

    // MARK: - Completion

    /// `(status, body, contentType)` on success.
    private typealias Response = (status: Int, body: Data, contentType: String)

    private func finish(_ outcome: Result<Response, Error>) {
        switch outcome {
        case let .success((status, data, contentType)):
            guard let url = request.url,
                  let response = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    // `ServerSetupViewModel.testConnection()` rewrites the
                    // persisted scheme from `client.lastResponseURL`, so this
                    // must be the request URL exactly — anything else silently
                    // changes the server config the test just entered.
                    headerFields: ["Content-Type": contentType]
                  ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

// MARK: - Certificate failures (#466)

extension UITestStubURLProtocol {
    /// The error an `https://` request with no trust fails with: a certificate
    /// refusal carrying the peer trust, as `URLSession` reports one.
    static func certificateFailure(for url: URL, scenario: UITestScenario) -> URLError {
        guard let trust = fixtureTrust(for: scenario) else {
            return URLError(.serverCertificateUntrusted)
        }
        return URLError(.serverCertificateUntrusted, userInfo: [
            NSURLErrorFailingURLErrorKey: url,
            NSURLErrorFailingURLPeerTrustErrorKey: trust
        ])
    }

    /// Whether the app's trust registry accepts the scenario's certificate
    /// for `url`'s origin, decided as a challenge is (`decide`, which also
    /// reports a refusal). Off the main actor: the stub loads on its own
    /// queue.
    private static func registryAccepts(_ url: URL, scenario: UITestScenario) -> Bool {
        if scenario == .certificateChangesMidSession, let trigger = UITestConfiguration.certificateSwitchPath,
           url.path.hasSuffix(trigger) {
            certificateSwitch.withLock { $0 = true }
        }
        guard let origin = ServerOrigin(url: url), let trust = fixtureTrust(for: scenario) else { return false }
        return ServerTrustRegistry.shared.decide(trust, host: origin.host, port: origin.port) == .accept
    }

    /// `selfSignedB` under `.changedCertificate` (the seeded trust is A's);
    /// `selfSignedA` otherwise, or in the name case `nameLeaf` with `testCA`
    /// as its only anchor, evaluated at a date inside the leaf's 800 days (as
    /// `ServerTrustPolicyTests.nameLeafVerifyDate`). Under
    /// `.lapsedNameCertificate`, `nameLeaf` with no anchor, so its chain
    /// fails as a lapsed one would. Never fetches.
    private static func fixtureTrust(for scenario: UITestScenario) -> SecTrust? {
        let nameCase = scenario == .nameMismatchCertificate
        let presentsB = scenario == .changedCertificate
            || (scenario == .certificateChangesMidSession && certificateSwitch.withLock { $0 })
        let name = nameCase || scenario == .lapsedNameCertificate ? "nameLeaf" : presentsB ? "selfSignedB" : "selfSignedA"
        guard let leaf = fixtureCertificate(name) else { return nil }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(leaf, SecPolicyCreateSSL(true, nil), &trust) == errSecSuccess,
              let trust else { return nil }
        SecTrustSetNetworkFetchAllowed(trust, false)
        if nameCase, let ca = fixtureCertificate("testCA") {
            SecTrustSetAnchorCertificates(trust, [ca] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            SecTrustSetVerifyDate(trust, nameLeafVerifyDate as CFDate)
        }
        return trust
    }

    /// Whether `.certificateChangesMidSession` has seen its trigger, after
    /// which `selfSignedB` is presented for the rest of the launch.
    private static let certificateSwitch = OSAllocatedUnfairLock(initialState: false)

    /// 2026-12-23, inside `nameLeaf`'s validity.
    private static let nameLeafVerifyDate = Date(timeIntervalSince1970: 1_797_984_000)

    /// The DER copies in `UITestSupport/Fixtures`, bundled in Debug builds
    /// only (`project.yml`'s Release `EXCLUDED_SOURCE_FILE_NAMES`).
    private static func fixtureCertificate(_ name: String) -> SecCertificate? {
        guard let data = fixtureCertificateDER(name) else { return nil }
        return SecCertificateCreateWithData(nil, data as CFData)
    }

    /// The DER bytes of `uitest-<name>.der`; the harness seeds
    /// `.changedCertificate`'s trust from `selfSignedA`'s.
    static func fixtureCertificateDER(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: "uitest-\(name)", withExtension: "der") else { return nil }
        return try? Data(contentsOf: url)
    }
}

// MARK: - Authored ASS

extension UITestStubURLProtocol {
    /// A minimal but real ASS script, for the styled-subtitle path.
    ///
    /// Real because `ASSSubtitleRenderSession` hands it straight to libass:
    /// arbitrary bytes parse to zero events and render nothing, which is
    /// indistinguishable from the feature being broken. The single cue runs
    /// from the first second to well past any journey's runtime, so a test can
    /// never be flaky for having looked between cues.
    static var assScript: String {
        [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: 1920",
            "PlayResY: 1080",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour,"
                + " BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing,"
                + " Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Default,Helvetica,64,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,"
                + "0,0,0,0,100,100,0,0,1,2,1,2,20,20,40,0",
            "",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
            "Dialogue: 0,0:00:01.00,9:59:59.00,Default,,0,0,0,,\(UITestFixtureIdentity.styledSubtitleCueText)",
            // Top-aligned, running the same span so both are always on screen.
            // `ass_set_use_margins` relocates regular events into the margins
            // and a top-aligned event is regular, so this lands ABOVE the
            // picture unless libass' frame starts at the picture's top edge —
            // see `ASSSubtitleRenderSession.Geometry.renderOriginY`.
            "Dialogue: 0,0:00:01.00,9:59:59.00,Default,,0,0,0,,{\\an8}\(UITestFixtureIdentity.styledSubtitleTopCueText)"
        ].joined(separator: "\n")
    }
}
#endif
