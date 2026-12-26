import SwiftUI

/// The zoom a page opens with from the card it was tapped on (iOS 18+): the card's picture grows into the
/// page, and shrinks back into the card on the way out. Earlier systems keep the slide.
private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

private struct ZoomSourceModifier: ViewModifier {
    let id: String?
    @Environment(\.zoomNamespace) private var namespace

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let id, let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct ZoomDestinationModifier: ViewModifier {
    let route: AppRoute
    @Environment(\.zoomNamespace) private var namespace

    private var sourceID: String? {
        switch route {
        case .album(let id, _), .playlist(let id, _), .artist(let id, _): return id
        default: return nil
        }
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let id = sourceID, let namespace {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    /// Marks a card as where the page with this browse id zooms out of.
    func zoomSource(_ browseId: String?) -> some View { modifier(ZoomSourceModifier(id: browseId)) }

    /// Opens an album, playlist or artist page by zooming out of its card.
    func zoomDestination(for route: AppRoute) -> some View { modifier(ZoomDestinationModifier(route: route)) }
}
