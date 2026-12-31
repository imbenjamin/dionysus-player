import SwiftUI

/// "Included In" on a movie's or show's page, as on iOS: the collections the
/// title belongs to, each opening its own page. Focus ids are
/// `collection.<id>`.
struct TVIncludedInRail: View {
    let collections: [MediaItem]
    let focus: FocusState<String?>.Binding
    @Environment(\.tvOpenRoute) private var open

    static let focusPrefix = "collection."
    static func focusID(_ collection: MediaItem) -> String { focusPrefix + collection.id }

    var body: some View {
        TVRail(
            title: String(localized: "Included In"),
            titleIdentifier: A11yID.TV.Detail.includedInHeading,
            groupIdentifier: A11yID.TV.Detail.includedInGroup,
            rowIdentifier: A11yID.TV.Detail.includedInRow
        ) {
            let shape = TVTileShape(items: collections)
            ForEach(collections) { collection in
                TVShapedTile(item: collection, shape: shape, identifier: A11yID.TV.Detail.includedIn(collection.id)) {
                    open(.assetDetail(itemID: collection.id, preloadedItem: collection))
                }
                .focused(focus, equals: Self.focusID(collection))
            }
        }
    }
}
