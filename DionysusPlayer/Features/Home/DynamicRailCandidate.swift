import Foundation

/// One eligible dynamic Home rail, discovered from the server's actual
/// genre/studio/person data (`HomeViewModel.loadDynamicRailCandidates`) —
/// not yet fetched into a `MediaCollectionRail`. Kept as its own
/// lightweight, directly-testable type rather than inlined into
/// `HomeViewModel` since `railTitle`'s formatting logic is worth pinning
/// down with its own unit tests, independent of any networking.
///
/// An enum with associated values, not a struct with a `kind`/`category`
/// pair — `.genre`/`.studio` need a movie-vs-show split (Jellyfin's own
/// `/Genres`/`/Studios` are scoped by `IncludeItemTypes`), but `.actor`/
/// `.director` don't (`/Persons` has no such scoping, and there's no
/// product reason to split "Starring Tom Hanks" into a movies-only and a
/// shows-only rail) — a shared `kind` field would leave it meaningless on
/// two of the four cases.
enum DynamicRailCandidate: Hashable {
    /// `kind` is only ever `.movie` or `.series`.
    case genre(kind: BaseItemKind, name: String)
    /// Covers both movie studios and TV networks — Jellyfin has no
    /// separate "Network" concept, both are stored as `Studios`. The
    /// movie/show split shows up in `railTitle`'s wording, same as
    /// `.genre`. `kind` is only ever `.movie` or `.series`.
    case studio(kind: BaseItemKind, name: String)
    case actor(name: String)
    case director(name: String)
    /// Titles whose `ProductionYear` falls in `startYear...startYear + 9`
    /// (#169), `MediaItem.decade`'s rule, so a show's is its premiere year.
    /// Discovered from `/Years`, so only decades the library holds become
    /// candidates. `kind` is only ever `.movie` or `.series`.
    case decade(kind: BaseItemKind, startYear: Int)

    /// e.g. "Action Movies" / "Documentary Shows" for genres, "Movies from
    /// Marvel Studios" / "Shows from HBO" for studios, "Starring Tom Hanks"
    /// for actors, "Directed by Christopher Nolan" for directors.
    var railTitle: String {
        switch self {
        case .genre(let kind, let name):
            return kind == .movie ? "\(name) Movies" : "\(name) Shows"
        case .studio(let kind, let name):
            return kind == .movie ? "Movies from \(name)" : "Shows from \(name)"
        case .actor(let name):
            return "Starring \(name)"
        case .director(let name):
            return "Directed by \(name)"
        case .decade(let kind, let startYear):
            // Two digits from the 1930s on; four before, so the 1920s and
            // the 2020s never share a name.
            let decade = startYear < 1930 ? "\(startYear)s" : String(format: "%02ds", startYear % 100)
            return kind == .movie ? "\(decade) Movies" : "\(decade) Shows"
        }
    }

    /// This candidate's rail's "See All" link — the Movies/Shows grid,
    /// scoped to this candidate's `kind`, with the matching genre/studio
    /// filter preset (see `CollectionQuery`'s doc comment on why a
    /// preset filter, not just a preset parent/type). `nil` for
    /// `.actor`/`.director`: those rails span both movies and shows at once
    /// (see this type's doc comment on why they have no `kind`), which
    /// doesn't map onto a single-library `CollectionQuery` the way
    /// `.genre`/`.studio` (each pinned to one `kind`) do — and `Person`/
    /// `PersonTypes` isn't a `CollectionGridViewModel` filter facet at all,
    /// so there'd be nothing for a preset to seed even for a single
    /// library.
    ///
    /// - Parameters:
    ///   - moviesLibraryID/showsLibraryID: `HomeViewModel`'s own
    ///     already-resolved library IDs, passed in rather than looked up
    ///     here — this type has no `JellyfinAPIClient` of its own to look
    ///     them up with, same reasoning as `HomeViewModel.load()`'s curated
    ///     rails' own `seeAllQuery`s.
    func seeAllQuery(moviesLibraryID: String?, showsLibraryID: String?) -> CollectionQuery? {
        switch self {
        case .genre(let kind, let name):
            return CollectionQuery(
                title: kind == .movie ? String(localized: "Movies") : String(localized: "Shows"),
                parentID: kind == .movie ? moviesLibraryID : showsLibraryID,
                includeItemTypes: [kind.rawValue],
                initialGenre: name
            )
        case .studio(let kind, let name):
            return CollectionQuery(
                title: kind == .movie ? String(localized: "Movies") : String(localized: "Shows"),
                parentID: kind == .movie ? moviesLibraryID : showsLibraryID,
                includeItemTypes: [kind.rawValue],
                initialStudio: name
            )
        case .decade(let kind, let startYear):
            return CollectionQuery(
                title: kind == .movie ? String(localized: "Movies") : String(localized: "Shows"),
                parentID: kind == .movie ? moviesLibraryID : showsLibraryID,
                includeItemTypes: [kind.rawValue],
                initialDecade: startYear
            )
        case .actor, .director:
            return nil
        }
    }

    /// The distinct decades (start years, ascending) of a `/Years` answer,
    /// whose items carry the year as their `Name`. Implausible years are
    /// skipped: a typo'd "20251" would title its rail "50s", the 1950s' name.
    static func decades(fromYears years: [BaseItemDto]) -> [Int] {
        let values = years.compactMap { Int($0.name) }.filter { (1880...2099).contains($0) }
        return Set(values.map { ($0 / 10) * 10 }).sorted()
    }
}
