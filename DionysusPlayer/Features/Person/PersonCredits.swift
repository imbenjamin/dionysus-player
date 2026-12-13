import Foundation

/// One title on a person page, with what the person did on it (#18).
struct PersonCredit: Identifiable, Equatable {
    let item: MediaItem
    /// "as Jo March", "Director, Writer", "as Ellie · 9 episodes"; nil when the
    /// title's People don't name the person.
    let role: String?
    var id: String { item.id }

    /// The tile's second line in place of the usual one: "2019 · as Jo March",
    /// either part alone.
    var caption: String? {
        let parts = [item.yearText, role].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}

/// Builds a person page's Movies and Shows rails from Jellyfin's credit queries.
enum PersonCredits {
    /// - Parameters:
    ///   - direct: Movies and Series that credit the person themselves.
    ///   - episodes: Episodes that credit the person. `PersonIds` doesn't
    ///     match a show for its episodes' credits (checked on 12.4: a guest
    ///     star's show came back only as an episode), so each rolls up to its show.
    ///   - series: the shows `episodes` belong to that aren't in `direct`.
    static func build(
        personID: String, direct: [BaseItemDto], episodes: [BaseItemDto], series: [BaseItemDto], images: ImageURLBuilder
    ) -> (movies: [PersonCredit], shows: [PersonCredit]) {
        var episodesBySeries: [String: [BaseItemDto]] = [:]
        for episode in episodes {
            guard let seriesID = episode.seriesId else { continue }
            episodesBySeries[seriesID, default: []].append(episode)
        }

        var seen = Set<String>()
        var movies: [BaseItemDto] = []
        var shows: [BaseItemDto] = []
        for dto in direct + series where seen.insert(dto.id).inserted {
            switch dto.type {
            case .movie: movies.append(dto)
            case .series: shows.append(dto)
            default: break
            }
        }

        func credit(_ dto: BaseItemDto) -> PersonCredit {
            PersonCredit(item: MediaItem(dto: dto, images: images), role: role(for: dto))
        }
        func role(for dto: BaseItemDto) -> String? {
            let ownRoles = roles(personID: personID, people: dto.people ?? [])
            guard dto.type == .series, let rolledUp = episodesBySeries[dto.id] else { return joined(ownRoles) }
            var all = ownRoles
            for role in rolledUp.flatMap({ roles(personID: personID, people: $0.people ?? []) }) where !all.contains(role) {
                all.append(role)
            }
            guard ownRoles.isEmpty, !direct.contains(where: { $0.id == dto.id }) else { return joined(all) }
            // Only through episodes: say how many.
            let count = String(localized: "\(rolledUp.count) episodes")
            return [joined(all), count].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
        return (sortedNewestFirst(movies).map(credit), sortedNewestFirst(shows).map(credit))
    }

    /// The person's credits on one title, in server order, duplicates dropped,
    /// joined with ", "; nil when the title doesn't name them.
    static func role(personID: String, people: [BaseItemPerson]) -> String? {
        joined(roles(personID: personID, people: people))
    }

    private static func roles(personID: String, people: [BaseItemPerson]) -> [String] {
        var result: [String] = []
        for person in people where person.id == personID {
            let isActing = person.type == "Actor" || person.type == "GuestStar"
            let character = person.role?.trimmingCharacters(in: .whitespaces) ?? ""
            let role = switch (isActing, character.isEmpty) {
            case (true, false): String(localized: "as \(character)")
            case (true, true): String(localized: "Actor")
            // Jellyfin's own word, as Cast & Crew shows it.
            case (false, _): person.type ?? ""
            }
            if !role.isEmpty, !result.contains(role) { result.append(role) }
        }
        return result
    }

    private static func joined(_ roles: [String]) -> String? {
        roles.isEmpty ? nil : roles.joined(separator: ", ")
    }

    private static func sortedNewestFirst(_ items: [BaseItemDto]) -> [BaseItemDto] {
        func key(_ dto: BaseItemDto) -> Date {
            dto.premiereDate
                ?? dto.productionYear.flatMap { DateComponents(calendar: Calendar(identifier: .gregorian), year: $0).date }
                ?? .distantPast
        }
        return items.sorted { key($0) != key($1) ? key($0) > key($1) : $0.name < $1.name }
    }
}
