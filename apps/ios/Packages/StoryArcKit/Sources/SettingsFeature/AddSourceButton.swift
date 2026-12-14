internal import SwiftUI

internal import StoryArcCore

/// The way in, task 17.9 moves here from the library toolbar.
///
/// Its own kind labels rather than the library's `SourceKind.titleKey`/`explanationKey`:
/// `SourcesSettings`' own doc comment gives the reason already, for the icon and the state
/// wording — a feature module never depends on another, so each names a shared domain enum
/// in its own catalogue.
struct AddSourceButton: View {
    let onAddFolder: () -> Void
    let onImport: () -> Void
    let onAddCatalogue: () -> Void
    let onAddKavita: () -> Void
    let onAddShare: () -> Void
    var onAddRepositories: () -> Void = {}

    var body: some View {
        Menu {
            item(.localFolder, onAddFolder)
            Button(action: onImport) {
                Text("sources.add.import", bundle: .module)
                Image(systemName: "square.and.arrow.down")
            }
            item(.opdsCatalog, onAddCatalogue)
            item(.kavitaServer, onAddKavita)
            item(.networkShare, onAddShare)
            Button(action: onAddRepositories) {
                Text("sources.add.repositories", bundle: .module)
                Image(systemName: "shippingbox")
            }
        } label: {
            Text("sources.add", bundle: .module)
        }
    }

    @ViewBuilder
    private func item(_ kind: SourceKind, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(kind.addLabelKey, bundle: .module)
            Image(systemName: kind.addSymbolName)
        }
    }
}

/// How the four source kinds are named and drawn on this screen's own add button.
///
/// `SourceKind` lives in `StoryArcCore` and carries no resources, and a feature module never
/// depends on another: `SourcesSettings.symbol(for:)` maps the same four icons for its own
/// row and is `private` to that type, so this is its own copy rather than a shared one —
/// SF Symbols only, matching DESIGN.md §8, the same rule that function's own doc states.
private extension SourceKind {
    var addSymbolName: String {
        switch self {
        case .localFolder: "folder"
        case .networkShare: "externaldrive.connected.to.line.below"
        case .opdsCatalog: "dot.radiowaves.up.forward"
        case .kavitaServer: "server.rack"
        }
    }

    var addLabelKey: LocalizedStringKey {
        switch self {
        case .localFolder: "sources.add.folder"
        case .networkShare: "sources.add.share"
        case .opdsCatalog: "sources.add.catalogue"
        case .kavitaServer: "sources.add.kavita"
        }
    }
}
