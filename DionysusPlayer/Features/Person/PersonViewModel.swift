import Foundation
import Observation

/// A person page (#18): who they are, then the titles on the server that
/// credit them, as Movies and Shows. Shared by both apps.
@Observable
@MainActor
final class PersonViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
        /// The server has no such person. Retrying can't help.
        case notFound
    }

    private(set) var loadState: LoadState = .idle
    /// The cast entry's until the person loads, so the header draws at once.
    private(set) var name: String
    private(set) var portraitURL: URL?
    /// The same picture at up to 2000px, for the full-screen photo (both apps).
    private(set) var fullPortraitURL: URL?
    private(set) var lifeLine: String?
    private(set) var bio: String?
    /// IMDb, then TMDB, whichever the server lists (iOS only: tvOS has no browser).
    private(set) var links: [PersonLink] = []
    private(set) var movies: [PersonCredit] = []
    private(set) var shows: [PersonCredit] = []

    let personID: String
    private let client: JellyfinAPIClient
    private let userID: String
    private var inFlightLoad: Task<Void, Never>?

    init(client: JellyfinAPIClient, userID: String, personID: String, preloaded: CastMember?) {
        self.client = client
        self.userID = userID
        self.personID = personID
        name = preloaded?.name ?? ""
        portraitURL = preloaded?.imageURL
        fullPortraitURL = portraitURL
    }

    /// In a task of its own, as `AssetDetailViewModel.loadIfNeeded()`: the
    /// Apple TV's full-screen covers cancel a view's `.task`.
    func loadIfNeeded() async {
        if let inFlightLoad {
            await inFlightLoad.value
            return
        }
        guard loadState == .idle else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.load()
        }
        inFlightLoad = task
        await task.value
        inFlightLoad = nil
    }

    func load() async {
        loadState = .loading
        let images = await client.makeImageURLBuilder()
        async let personResult = client.item(userID: userID, itemID: personID, fields: "Overview,ProductionLocations,ExternalUrls")
        async let creditsResult = credits(images: images)
        do {
            let person: BaseItemDto
            do {
                person = try await personResult
            } catch let error as JellyfinAPIError where error.isNotFound {
                _ = try? await creditsResult
                loadState = .notFound
                return
            }
            let credits = try await creditsResult
            name = person.name
            if let tag = person.imageTags?["Primary"] {
                portraitURL = images.url(itemID: person.id, imageType: "Primary", tag: tag, maxWidth: 600)
                fullPortraitURL = images.url(itemID: person.id, imageType: "Primary", tag: tag, maxWidth: 2000)
            }
            lifeLine = PersonLifeLine.text(birth: person.premiereDate, death: person.endDate, place: person.productionLocations)
            links = PersonLink.links(from: person.externalUrls)
            bio = person.overview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? person.overview : nil
            (movies, shows) = credits
            loadState = .loaded
        } catch {
            loadState = .failed((error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't load this person."))
        }
    }

    /// Back from the background or on show again: the titles' watched state
    /// and progress may have changed. No spinner; a failure keeps what's shown.
    func refresh() async {
        guard loadState == .loaded else { return }
        let images = await client.makeImageURLBuilder()
        guard let credits = try? await credits(images: images) else { return }
        (movies, shows) = credits
    }

    private func credits(images: ImageURLBuilder) async throws -> (movies: [PersonCredit], shows: [PersonCredit]) {
        let fields = JellyfinAPIClient.defaultFields + ",People"
        let sortBy = "PremiereDate,ProductionYear,SortName"
        async let direct = client.items(
            userID: userID, includeItemTypes: ["Movie", "Series"], sortBy: sortBy, sortOrder: "Descending",
            personIDs: [personID], fields: fields
        )
        async let episodes = client.items(
            userID: userID, includeItemTypes: ["Episode"], sortBy: sortBy, sortOrder: "Descending",
            personIDs: [personID], fields: fields
        )
        let directItems = try await direct.items
        let episodeItems = try await episodes.items
        let listed = Set(directItems.map(\.id))
        var missing: [String] = []
        for case let seriesID? in episodeItems.map(\.seriesId) where !listed.contains(seriesID) && !missing.contains(seriesID) {
            missing.append(seriesID)
        }
        // A failure here drops only the shows reached through episodes.
        let series = missing.isEmpty ? [] : (try? await client.items(
            userID: userID, includeItemTypes: ["Series"], ids: missing
        ).items) ?? []
        return PersonCredits.build(personID: personID, direct: directItems, episodes: episodeItems, series: series, images: images)
    }
}

/// A link out to a person's page elsewhere (Benjamin, 2026-12-11).
struct PersonLink: Equatable, Identifiable {
    let name: String
    let url: URL
    var id: String { name }

    /// IMDb then TMDB, each once, and only over https: the server's text
    /// decides where Safari goes.
    static func links(from urls: [ExternalUrl]?) -> [PersonLink] {
        ["IMDb", "TMDB"].compactMap { name in
            urls?.lazy
                .filter { $0.name == name }
                .compactMap { URL(string: $0.url) }
                .first { $0.scheme == "https" && $0.host() != nil }
                .map { PersonLink(name: name, url: $0) }
        }
    }
}
