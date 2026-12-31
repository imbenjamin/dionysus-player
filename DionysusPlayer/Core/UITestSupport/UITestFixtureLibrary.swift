#if DEBUG
import Foundation

/// The deterministic catalogue `UITestStubURLProtocol` serves.
///
/// Built as `BaseItemDto` values encoded with `JellyfinJSON.encoder` rather than
/// checked in as raw JSON. Hand-written JSON would be closer to a real server's
/// wire format but rots silently — a DTO gains a field and nothing fails until
/// a test does, confusingly. Constructing DTOs makes a shape change a compile
/// error, and the shared encoder guarantees the decoder's expected bytes.
///
/// This does not cover wire-format fidelity, an unexpected shape from a real
/// Jellyfin. That belongs to the unit suite's raw-JSON fixtures; these exist to
/// give the UI stable data to render.
enum UITestFixtureLibrary {
    // MARK: - Identity

    // From `UITestFixtureIdentity`, compiled into the UI test target too: the
    // tests and the stub must agree, and a second copy is how they stop.
    static let moviesLibraryID = UITestFixtureIdentity.moviesLibraryID
    static let showsLibraryID = UITestFixtureIdentity.showsLibraryID
    static let boxSetsLibraryID = UITestFixtureIdentity.boxSetsLibraryID
    static let playlistsLibraryID = UITestFixtureIdentity.playlistsLibraryID
    static let animeLibraryID = UITestFixtureIdentity.animeLibraryID
    static let documentariesLibraryID = UITestFixtureIdentity.documentariesLibraryID
    static let musicLibraryID = UITestFixtureIdentity.musicLibraryID

    static let seriesID = UITestFixtureIdentity.seriesID
    static let boxSetID = UITestFixtureIdentity.boxSetID
    static let playlistID = UITestFixtureIdentity.playlistID
    static let secondPlaylistID = UITestFixtureIdentity.secondPlaylistID
    static let secondPlaylistName = UITestFixtureIdentity.secondPlaylistName
    static let readOnlyPlaylistID = UITestFixtureIdentity.readOnlyPlaylistID
    static let readOnlyPlaylistName = UITestFixtureIdentity.readOnlyPlaylistName

    // MARK: - Libraries

    static let libraries: [BaseItemDto] = [
        library(id: moviesLibraryID, name: "Movies", collectionType: JellyfinCollectionType.movies),
        library(id: showsLibraryID, name: "TV Shows", collectionType: JellyfinCollectionType.tvShows),
        library(id: boxSetsLibraryID, name: "Collections", collectionType: JellyfinCollectionType.boxSets),
        library(id: playlistsLibraryID, name: "Playlists", collectionType: JellyfinCollectionType.playlists)
    ]

    /// The `manyLibraries` scenario's `/Views`: over the Apple TV sidebar's
    /// fold threshold once the Music library is suppressed.
    static let manyLibraries: [BaseItemDto] = libraries + [
        library(id: animeLibraryID, name: "Anime", collectionType: JellyfinCollectionType.tvShows),
        library(id: documentariesLibraryID, name: "Documentaries", collectionType: JellyfinCollectionType.movies),
        library(id: musicLibraryID, name: "Music", collectionType: JellyfinCollectionType.music)
    ]

    // MARK: - Movies

    /// Twelve movies across four genres, three studios and three decades, with a
    /// spread of watched and favourite state. That spread makes
    /// `CollectionGridView`'s cascading facets testable: every combination the
    /// UI offers must leave a result, which is only meaningful over data with
    /// real cardinality.
    static let movies: [BaseItemDto] = {
        let specs: [(title: String, year: Int, genre: String, studio: String, watched: Bool, favorite: Bool)] = [
            ("The Quiet Ascent",      2021, "Drama",  "Aurora Pictures",    false, true),
            ("Signal Fire",           2019, "Sci-Fi", "Northlight Studios", true,  false),
            ("Harbour Lights",        2018, "Drama",  "Vantage Film",       false, false),
            ("Iron Meridian",         2016, "Action", "Aurora Pictures",    true,  true),
            ("The Longest Winter",    2014, "Drama",  "Northlight Studios", false, false),
            ("Paper Aeroplanes",      2012, "Comedy", "Vantage Film",       true,  false),
            ("Orbital Decay",         2009, "Sci-Fi", "Aurora Pictures",    false, false),
            ("Second Sunrise",        2007, "Drama",  "Northlight Studios", false, true),
            ("The Cartographer",      2004, "Drama",  "Vantage Film",       true,  false),
            ("Nightshift",            2001, "Action", "Aurora Pictures",    false, false),
            ("Small Mercies",         1998, "Comedy", "Northlight Studios", true,  false),
            ("The Salt Road",         1994, "Action", "Vantage Film",       false, false)
        ]

        return specs.enumerated().map { index, spec in
            var item = base(
                id: UITestFixtureIdentity.movieID(index + 1),
                name: spec.title,
                type: .movie
            )
            item.overview = "\(spec.title) is a \(spec.genre.lowercased()) feature produced by \(spec.studio)."
            item.taglines = ["Every road leads somewhere."]
            item.productionYear = spec.year
            item.premiereDate = date(year: spec.year, month: 6, day: 1)
            item.communityRating = 6.0 + Double(index % 4) * 0.7
            // Critics scores (#79): movie 1 fresh, movie 2 rotten, the rest
            // none. Movie 3's audience score is a percentage, which the
            // detail page hides, as an NFO can leave it.
            switch index {
            case 0: item.criticRating = 94
            case 1: item.criticRating = 42
            case 2: item.communityRating = 85
            default: break
            }
            item.officialRating = index % 3 == 0 ? "PG-13" : "15"
            item.genres = [spec.genre]
            item.studios = [NameGuidPair(name: spec.studio, id: studioID(spec.studio))]
            item.runTimeTicks = ticks(minutes: 92 + index * 3)
            item.userData = UserItemDataDto(
                playbackPositionTicks: index == 1 ? ticks(minutes: 20) : 0,
                playedPercentage: index == 1 ? 21 : (spec.watched ? 100 : 0),
                // The part-watched fixture is a rewatch stopped partway: played
                // (its `spec.watched`) with a position, as Jellyfin leaves it.
                // `MediaItem.canResume` offers Resume and Restart for it
                // (Benjamin, 2026-10-14), which the detail journeys pin.
                played: spec.watched,
                isFavorite: spec.favorite
            )
            item.mediaSources = mediaSources(for: item, scenario: UITestConfiguration.scenario)
            item.people = cast(seed: index)
            item.chapters = chapters(runtimeMinutes: 92 + index * 3)
            switch item.id {
            case UITestFixtureIdentity.trailerFileMovieID:
                item.localTrailerCount = 1
                item.remoteTrailers = [MediaUrl(url: UITestFixtureIdentity.youTubeTrailerURL, name: "Official Trailer")]
            case UITestFixtureIdentity.youTubeTrailerMovieID:
                item.remoteTrailers = [MediaUrl(url: UITestFixtureIdentity.youTubeTrailerURL, name: "Official Trailer")]
            default:
                break
            }
            return item
        }
    }()

    /// The trailer-file movie's trailer: an extra, typed as Jellyfin types
    /// one (`Unknown` here), never listed in a library.
    static let trailerFile: BaseItemDto = {
        let movie = movies.first { $0.id == UITestFixtureIdentity.trailerFileMovieID }!
        var item = base(id: UITestFixtureIdentity.trailerFileID, name: movie.name, type: .unknown)
        item.runTimeTicks = ticks(minutes: 2)
        item.mediaSources = mediaSources(for: item, scenario: UITestConfiguration.scenario)
        return item
    }()

    // MARK: - Series, seasons, episodes

    static let series: BaseItemDto = {
        var item = base(id: seriesID, name: UITestFixtureIdentity.seriesName, type: .series)
        item.overview = "A research crew overwinters at the edge of the ice."
        item.productionYear = 2020
        item.premiereDate = date(year: 2020, month: 1, day: 12)
        item.communityRating = 8.4
        item.officialRating = "15"
        item.genres = ["Drama", "Sci-Fi"]
        item.studios = [NameGuidPair(name: "Northlight Studios", id: studioID("Northlight Studios"))]
        item.childCount = 2
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        if UITestConfiguration.scenario == .showTrailers {
            item.remoteTrailers = [MediaUrl(url: UITestFixtureIdentity.youTubeTrailerURL, name: "Official Trailer")]
        }
        return item
    }()

    static let seasons: [BaseItemDto] = (1...2).map { number in
        var item = base(id: "season-\(number)", name: "Season \(number)", type: .season)
        item.seriesId = seriesID
        item.seriesName = UITestFixtureIdentity.seriesName
        item.indexNumber = number
        item.childCount = 3
        item.recursiveItemCount = 3
        item.productionYear = 2019 + number
        if UITestConfiguration.scenario == .showTrailers, number == 1 { item.localTrailerCount = 1 }
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }

    static let episodes: [BaseItemDto] = seasons.flatMap { season in
        (1...3).map { number in
            let seasonNumber = season.indexNumber ?? 1
            var item = base(
                id: "episode-s\(seasonNumber)e\(number)",
                name: "Episode \(number)",
                type: .episode
            )
            item.overview = "Season \(seasonNumber), episode \(number)."
            item.seriesId = seriesID
            item.seriesName = UITestFixtureIdentity.seriesName
            item.seasonId = season.id
            item.seasonName = season.name
            item.indexNumber = number
            item.parentIndexNumber = seasonNumber
            item.runTimeTicks = ticks(minutes: 48)
            item.premiereDate = date(year: 2019 + seasonNumber, month: number, day: 5)
            // Part-watched, so Continue Watching and Next Up both have
            // something to show.
            // `.watchedEpisodes` has all of Season 1 watched instead (#437).
            let isWatched = seasonNumber == 1
                && [.watchedEpisodes, .watchedEpisodesPartialFailure].contains(UITestConfiguration.scenario)
            let isPartWatched = seasonNumber == 1 && number == 1 && !isWatched
            item.userData = UserItemDataDto(
                playbackPositionTicks: isPartWatched ? ticks(minutes: 12) : 0,
                playedPercentage: isPartWatched ? 25 : (isWatched ? 100 : 0),
                played: isWatched,
                isFavorite: false
            )
            item.mediaSources = mediaSources(for: item, scenario: UITestConfiguration.scenario)
            // The person page's roll-up (#18): a guest credit the show itself doesn't carry.
            if item.id == UITestFixtureIdentity.guestEpisodeID {
                item.people = [BaseItemPerson(
                    id: UITestFixtureIdentity.personWithBioID, name: UITestFixtureIdentity.personWithBioName,
                    role: "Ellie", type: "GuestStar", primaryImageTag: "mara-ellis-primary"
                )]
            }
            // Play's episode under `.showTrailers` has a trailer of its own.
            if UITestConfiguration.scenario == .showTrailers, seasonNumber == 1, number == 2 {
                item.remoteTrailers = [MediaUrl(url: UITestFixtureIdentity.youTubeTrailerURL, name: "Episode Trailer")]
            }
            item.chapters = chapters(runtimeMinutes: 48)
            return item
        }
    }

    // MARK: - Box set and playlist

    static let boxSet: BaseItemDto = {
        var item = base(id: boxSetID, name: "The Aurora Trilogy", type: .boxSet)
        item.overview = "Three features from Aurora Pictures."
        item.childCount = 3
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }()

    /// Members of `boxSet`, in the order the detail screen should list them.
    static var boxSetMembers: [BaseItemDto] {
        let members = movies.filter { $0.studios?.first?.name == "Aurora Pictures" }
        return UITestConfiguration.scenario == .showInCollection ? members + [series] : members
    }

    static let playlist: BaseItemDto = {
        var item = base(id: playlistID, name: "Weekend Watchlist", type: .playlist)
        item.overview = "A short queue for testing sequential Up Next."
        item.childCount = 4
        item.mediaType = "Video"
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }()

    /// A second editable playlist, so the picker offers a real choice rather
    /// than one row. Ships empty, and with no description, which is how most
    /// real playlists look: `AssetDetailJourneyTests` checks its page has no
    /// About panel.
    static let secondPlaylist: BaseItemDto = {
        var item = base(id: secondPlaylistID, name: secondPlaylistName, type: .playlist)
        item.childCount = 0
        item.mediaType = "Video"
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }()

    /// A playlist this user can see but not edit: the stub answers its
    /// permissions lookup with Jellyfin's 404, so `editablePlaylists` must
    /// filter it out. Still present in the catalogue, and so in the Playlists
    /// grid — a filter that only ever sees editable playlists proves nothing.
    static let readOnlyPlaylist: BaseItemDto = {
        var item = base(id: readOnlyPlaylistID, name: readOnlyPlaylistName, type: .playlist)
        item.overview = "Shared with this user, but read-only."
        item.childCount = 0
        item.mediaType = "Video"
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }()

    /// A playlist the app created during a run, shaped like anything else in
    /// the catalogue so the picker and the Playlists grid both render it.
    /// `UITestStubURLProtocol` owns the id and the recorded list; this is only
    /// the shape.
    static func createdPlaylist(id: String, name: String) -> BaseItemDto {
        var item = base(id: id, name: name, type: .playlist)
        item.childCount = 0
        item.mediaType = "Video"
        item.userData = UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: false)
        return item
    }

    /// Each member gets its own `playlistItemId`, distinct from the item's `id`
    /// (see `MediaItem.playlistItemID`), which `PlaylistItemList` and
    /// `removeFromPlaylist` key rows on. Safe to stamp here rather than on the
    /// shared fixtures: `BaseItemDto` is a value type, so the slice already
    /// copies and the originals stay untouched.
    static var playlistMembers: [BaseItemDto] {
        var members = Array(movies.prefix(3)) + [episodes[0]]
        for index in members.indices {
            members[index].playlistItemId = "playlist-entry-\(index + 1)"
        }
        return members
    }

    // MARK: - Flat lookup

    /// Every addressable item by id, which `/Users/{id}/Items/{itemID}` resolves
    /// against.
    static let allItems: [String: BaseItemDto] = {
        let everything = libraries + movies + [series] + seasons + episodes + [boxSet] + playlists + [trailerFile] + people
        return Dictionary(uniqueKeysWithValues: everything.map { ($0.id, $0) })
    }()

    /// The person pages' people (#18): addressable, never browsable.
    static let people: [BaseItemDto] = {
        var mara = BaseItemDto(id: UITestFixtureIdentity.personWithBioID, name: UITestFixtureIdentity.personWithBioName, type: .person)
        mara.overview = """
            Mara Ellis is a fixture actor whose biography runs long enough to be cut at four lines on a phone. \
            She began on stage in Santiago before moving to film, where she has played explorers, detectives and \
            one memorable lighthouse keeper. Critics praise her stillness; directors praise her punctuality. \
            She lives with two cats and a large collection of maps, none of which are accurate.

            Her second paragraph exists so the Apple TV's full biography has more than one paragraph to focus.
            """
        mara.premiereDate = date(year: 1975, month: 4, day: 2)
        mara.productionLocations = ["Santiago, Chile", "Santiago, CL"]
        mara.imageTags = ["Primary": "mara-ellis-primary"]
        mara.externalUrls = [
            ExternalUrl(name: "IMDb", url: "https://www.imdb.com/name/nm0000000"),
            ExternalUrl(name: "TheTVDB", url: "https://www.thetvdb.com/people/0"),
            ExternalUrl(name: "TMDB", url: "https://www.themoviedb.org/person/0"),
        ]
        let peter = BaseItemDto(id: UITestFixtureIdentity.personWithoutBioID, name: "Peter Vance", type: .person)
        var julian = BaseItemDto(id: UITestFixtureIdentity.deceasedPersonID, name: "Julian Frost", type: .person)
        julian.premiereDate = date(year: 1948, month: 6, day: 20)
        julian.endDate = date(year: 2019, month: 3, day: 14)
        julian.productionLocations = ["Leeds, England"]
        return [mara, peter, julian]
    }()

    /// Every playlist in `SortName` order, which is also the picker's order
    /// minus `readOnlyPlaylist`.
    static let playlists: [BaseItemDto] = [secondPlaylist, readOnlyPlaylist, playlist]

    /// Everything a recursive unscoped browse can return. Libraries are
    /// excluded, since Jellyfin doesn't return views from `/Items`.
    static let browsableItems: [BaseItemDto] = movies + [series] + seasons + episodes + [boxSet] + playlists

    // MARK: - Server identity

    static var publicSystemInfo: PublicSystemInfo {
        PublicSystemInfo(
            localAddress: UITestConfiguration.stubServerURL.absoluteString,
            serverName: UITestConfiguration.stubServerName,
            version: "10.10.3",
            productName: "Jellyfin Server",
            id: UITestFixtureIdentity.serverSystemID
        )
    }

    static var authenticationResult: AuthenticationResult {
        AuthenticationResult(
            user: user,
            accessToken: UITestConfiguration.stubAccessToken,
            serverId: "uitest-server-0001"
        )
    }

    /// What signing in as the passwordless fixture user answers.
    static var guestAuthenticationResult: AuthenticationResult {
        AuthenticationResult(
            user: publicUsers[1],
            accessToken: UITestConfiguration.stubAccessToken,
            serverId: "uitest-server-0001"
        )
    }

    static var user: UserDto {
        UserDto(
            id: UITestConfiguration.stubUserID,
            name: UITestConfiguration.stubUsername,
            hasPassword: true,
            primaryImageTag: "avatar-tag"
        )
    }

    /// `/Users/Public`: the signed-in fixture user, who has a password, and
    /// one who doesn't.
    static var publicUsers: [UserDto] {
        [
            user,
            UserDto(
                id: UITestFixtureIdentity.passwordlessUserID,
                name: UITestFixtureIdentity.passwordlessUsername,
                hasPassword: false
            )
        ]
    }

    /// The `manyUsers` scenario's `/Users/Public`: six, so with "Other" there
    /// are seven lockups, more than fit across an Apple TV screen.
    static var manyPublicUsers: [UserDto] {
        publicUsers + UITestFixtureIdentity.extraUserIDs.map { UserDto(id: $0, name: $0.capitalized, hasPassword: true) }
    }

    static var brandingConfiguration: BrandingConfiguration {
        BrandingConfiguration(loginDisclaimer: UITestFixtureIdentity.loginDisclaimer, splashscreenEnabled: true)
    }

    // MARK: - Construction helpers

    private static func base(id: String, name: String, type: BaseItemKind) -> BaseItemDto {
        var item = BaseItemDto(id: id, name: name, type: type)
        // Every tile asks `ImageURLBuilder` for artwork keyed off these tags,
        // and the stub answers with a generated PNG, so populating them
        // exercises the real image path rather than `MediaPlaceholderBox`.
        item.imageTags = ["Primary": "\(id)-primary", "Thumb": "\(id)-thumb", "Logo": "\(id)-logo"]
        item.backdropImageTags = ["\(id)-backdrop"]
        item.mediaType = "Video"
        // The fixture user can delete everything, so a deletion journey has
        // something to act on. `UITestStubURLProtocol` clears this for
        // `.noDeletePermission`, covering both halves of the gate from one
        // catalogue.
        item.canDelete = true
        return item
    }

    private static func library(id: String, name: String, collectionType: String) -> BaseItemDto {
        var item = BaseItemDto(id: id, name: name, type: .collectionFolder)
        item.collectionType = collectionType
        item.imageTags = ["Primary": "\(id)-primary"]
        return item
    }

    /// Stable across launches, unlike `hashValue`: Swift seeds string hashing
    /// per process, so a hash-derived id would differ between the app and any
    /// test predicting it.
    private static func studioID(_ name: String) -> String {
        "studio-" + name.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    /// The sources an item carries. One in every scenario but
    /// `.multipleVersions`, which gives some of the catalogue the several
    /// versions a library holds when a title exists in more than one file, so
    /// the version choice has something to offer on a movie, a whole season
    /// (every episode alike) and a mixed one.
    ///
    /// Takes the scenario rather than reading it, so a unit test can ask for
    /// either without touching the process's launch arguments. Source ids
    /// extend the item's id (`movie-01-4k`) so a journey can name one.
    static func mediaSources(for item: BaseItemDto, scenario: UITestScenario) -> [MediaSourceInfo] {
        var single = mediaSource(for: item)
        // `.slowSubtitleFonts` too: a transcode is a route that fetches fonts
        // from the server, where direct play waits for the engine's own.
        if scenario == .transcode || scenario == .slowSubtitleFonts {
            // The shape Jellyfin answers a transcode with: a path on the
            // server, resolved against its address by the client.
            single.transcodingUrl = "/videos/\(item.id)/master.m3u8?MediaSourceId=\(single.id ?? "")&PlaySessionId=uitest-play-session"
        }
        guard scenario == .multipleVersions else { return [single] }

        /// The same file at another resolution and dynamic range: the video
        /// stream is the only thing that differs, so audio and subtitle tracks
        /// (and the journeys that pick them) behave as on any other source.
        func resolutionVariant(id suffix: String, width: Int, height: Int, hdr: Bool) -> MediaSourceInfo {
            var source = single
            source.id = "\(item.id)-\(suffix)"
            // Named as two files of one title are (a bracketed tag, no
            // " - edition" suffix), so `MediaVersion` labels them by their
            // video rather than finding a canonical name among them.
            source.name = "\(item.name) [\(suffix)]"
            source.mediaStreams = source.mediaStreams?.map { stream in
                guard stream.type == "Video" else { return stream }
                var video = stream
                video.width = width
                video.height = height
                video.videoRange = hdr ? "HDR" : "SDR"
                video.videoRangeType = hdr ? "HDR10" : "SDR"
                return video
            }
            return source
        }
        let fourK = resolutionVariant(id: "4k", width: 3840, height: 2160, hdr: true)
        let hd = resolutionVariant(id: "1080p", width: 1920, height: 1080, hdr: false)

        /// A second cut named the way Jellyfin groups versions: the canonical
        /// name, then `" - <edition>"`.
        func edition(_ idSuffix: String, _ name: String) -> [MediaSourceInfo] {
            var original = single
            original.id = "\(item.id)-original"
            var cut = single
            cut.id = "\(item.id)-\(idSuffix)"
            cut.name = "\(item.name) - \(name)"
            return [original, cut]
        }

        switch item.id {
        case UITestFixtureIdentity.movieID(1), "episode-s1e1", "episode-s1e2", "episode-s1e3", "episode-s2e1":
            return [fourK, hd]
        case UITestFixtureIdentity.movieID(2):
            return edition("directors-cut", "Director's Cut")
        case "episode-s2e2":
            return edition("extended", "Extended Edition")
        default:
            return [single]
        }
    }

    private static func mediaSource(for item: BaseItemDto) -> MediaSourceInfo {
        var source = MediaSourceInfo(id: "source-\(item.id)")
        source.name = item.name
        source.container = "mkv"
        source.isRemote = false
        source.supportsDirectPlay = true
        source.supportsDirectStream = true
        source.supportsTranscoding = true
        source.runTimeTicks = item.runTimeTicks
        source.bitrate = 18_000_000
        source.size = 6_400_000_000
        source.mediaStreams = [
            videoStream(),
            audioStream(index: 1, language: "eng", codec: "eac3", channels: 6, isDefault: true),
            audioStream(index: 2, language: "fra", codec: "aac", channels: 2, isDefault: false),
            subtitleStream(index: 3, language: "eng", isForced: false),
            subtitleStream(index: 4, language: "eng", isForced: true),
            // Embedded ASS, pairing with `PreviewPlaybackEngine`'s own ASS
            // track. Note the index does not match that track's id — which is
            // the point: the two are numbered independently, and the app maps
            // them by ordinal.
            assSubtitleStream(index: 6, language: "eng")
        ]
        // A font the authored-ASS track's script would be typeset in, plus the
        // cover art a container routinely also carries. Both are here so the
        // app's own filter has something to reject: fetching the JPEG would be
        // a download spent on bytes `CTFontManager` can only refuse.
        //
        // Declaring these at all is what puts every ASS journey through the
        // font-fetch path, since `PreviewPlaybackEngine` reports no attachments
        // of its own — exactly like the two routes this serves in production, a
        // server-side transcode and offline playback.
        source.mediaAttachments = [
            MediaAttachment(index: 7, codec: "mjpeg", fileName: "cover.jpg", mimeType: "image/jpeg"),
            MediaAttachment(
                index: 8, codec: "ttf", fileName: "Fixture Regular.ttf",
                mimeType: "application/x-truetype-font"
            )
        ]
        return source
    }

    private static func videoStream() -> MediaStream {
        var stream = MediaStream(index: 0, type: "Video")
        stream.codec = "hevc"
        stream.width = 3840
        stream.height = 2160
        stream.profile = "Main 10"
        stream.videoRange = "HDR"
        stream.videoRangeType = "HDR10"
        stream.realFrameRate = 23.976
        stream.averageFrameRate = 23.976
        stream.bitRate = 16_000_000
        stream.isDefault = true
        return stream
    }

    private static func audioStream(index: Int, language: String, codec: String, channels: Int, isDefault: Bool) -> MediaStream {
        var stream = MediaStream(index: index, type: "Audio")
        stream.codec = codec
        stream.language = language
        stream.channelLayout = channels == 6 ? "5.1" : "stereo"
        stream.bitRate = channels == 6 ? 768_000 : 192_000
        stream.isDefault = isDefault
        stream.displayTitle = "\(language.uppercased()) \(codec.uppercased())"
        return stream
    }

    /// An authored-ASS track, for the styled-subtitle path.
    private static func assSubtitleStream(index: Int, language: String) -> MediaStream {
        var stream = MediaStream(index: index, type: "Subtitle")
        stream.codec = "ass"
        stream.language = language
        stream.isForced = false
        stream.isExternal = false
        stream.displayTitle = "English (Styled)"
        return stream
    }

    private static func subtitleStream(index: Int, language: String, isForced: Bool) -> MediaStream {
        var stream = MediaStream(index: index, type: "Subtitle")
        stream.codec = "subrip"
        stream.language = language
        stream.isForced = isForced
        stream.isExternal = false
        stream.displayTitle = isForced ? "English (Forced)" : "English"
        return stream
    }

    private static func cast(seed: Int) -> [BaseItemPerson] {
        let names = ["Mara Ellis", "Julian Frost", "Nadia Okonkwo", "Peter Vance", "Rosa Lindqvist"]
        return (0..<3).map { offset in
            let name = names[(seed + offset) % names.count]
            let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
            return BaseItemPerson(
                id: "person-\(slug)",
                name: name,
                role: offset == 2 ? nil : "Character \(offset + 1)",
                type: offset == 2 ? "Director" : "Actor",
                primaryImageTag: "\(slug)-primary"
            )
        }
    }

    /// Four evenly spaced chapters. `MediaItem.chapters` needs at least two
    /// before any chapter UI appears, so fewer would silently disable the rail,
    /// the picker and scrubber snapping.
    private static func chapters(runtimeMinutes: Int) -> [ChapterInfoDto] {
        (0..<4).map { index in
            ChapterInfoDto(
                startPositionTicks: ticks(minutes: runtimeMinutes * index / 4),
                name: "Chapter \(index + 1)",
                imageTag: "chapter-\(index)"
            )
        }
    }

    static func ticks(minutes: Int) -> Int64 { Int64(minutes) * 60 * 10_000_000 }

    private static func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components) ?? .distantPast
    }
}
#endif
