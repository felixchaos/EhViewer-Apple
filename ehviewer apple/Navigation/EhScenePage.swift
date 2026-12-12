#if os(iOS)
import SwiftUI

/// A page pushed onto the window's scene stack, like Android's `startScene`: gallery detail
/// and the pages detail opens (metadata, previews, comments, related searches, cover search).
///
/// The layer that holds it shows only this page, and the page draws its own header
/// (docs/ios-shell-architecture.md). Pages never push these inside a `NavigationStack` of
/// their own while they are in the shell.
struct EhScenePage {
    let make: @MainActor () -> AnyView

    static func gallery(_ destination: WorkspaceGalleryDestination) -> EhScenePage {
        EhScenePage { AnyView(destination.view()) }
    }
}

/// Opens scene pages in the layer that shows the calling page. Absent outside the iOS shell.
struct EhSceneNavigation {
    let open: (EhScenePage) -> Void

    func openGallery(_ destination: WorkspaceGalleryDestination) {
        open(.gallery(destination))
    }
}

private struct EhSceneNavigationKey: EnvironmentKey {
    static let defaultValue: EhSceneNavigation? = nil
}

private struct EhSceneIsSettledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var ehSceneNavigation: EhSceneNavigation? {
        get { self[EhSceneNavigationKey.self] }
        set { self[EhSceneNavigationKey.self] = newValue }
    }

    /// False while scenes slide in or out. A scene's on-screen geometry is final only once
    /// the stack has settled, so UIKit attachments that match it (the fast scroller) wait.
    var ehSceneIsSettled: Bool {
        get { self[EhSceneIsSettledKey.self] }
        set { self[EhSceneIsSettledKey.self] = newValue }
    }
}
#endif

import SwiftUI

extension View {
    /// A sheet is its own surface with its own `NavigationStack`: what it pushes stays in the
    /// sheet, on its stack. Without this the sheet inherits the shell's scene environment and
    /// a page inside it would open scenes behind the sheet or draw scene headers.
    ///
    /// A sheet is a window of its own, so its dialogs dim the sheet, not the shell behind it.
    func ehSheetSurface() -> some View {
        #if os(iOS)
        environment(\.ehSceneNavigation, nil)
            .environment(\.ehSceneChrome, nil)
            .ehWindowOverlayHost(replacing: true)
        #else
        ehWindowOverlayHost(replacing: true)
        #endif
    }

    /// A page shown outside the iOS shell (macOS, previews) still owns a `NavigationStack`
    /// for its pushes. Inside the shell it pushes scene pages instead, so it must not add one:
    /// a nested stack would also keep hidden layers visible to VoiceOver.
    func ehNavigationStackUnlessScene(_ inScene: Bool) -> some View {
        EhPageNavigationStack(ownsStack: !inScene) { self }
    }
}

extension View {
    /// Opens a row's destination from a tap on the row itself, where no stack `NavigationLink`
    /// can take the tap (scene pages in the iOS shell). The row stays a container of its own
    /// elements (title, tags, row buttons) and offers "打开画廊" as its action, like favorites.
    @ViewBuilder
    func ehOpenOnTap(enabled: Bool, identifier: String? = nil,
                     perform open: @escaping () -> Void) -> some View {
        if enabled {
            contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: Text("打开画廊"), open)
                .accessibilityIdentifier(identifier ?? "")
        } else {
            self
        }
    }
}

/// A page's own `NavigationStack`, kept only outside the iOS shell (see
/// `ehNavigationStackUnlessScene`). Inside the shell the page pushes scene pages instead.
struct EhPageNavigationStack<Content: View>: View {
    var path: Binding<NavigationPath>? = nil
    let ownsStack: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !ownsStack {
            content()
        } else if let path {
            NavigationStack(path: path) { content() }
        } else {
            NavigationStack { content() }
        }
    }
}

extension View {
    /// The one header of a page detail pushes (gallery info, cover search, previews, comments).
    ///
    /// In the iOS shell the page is a scene with no navigation bar: it draws `EhPageHeader`
    /// (back, drawer, title, actions), like Android's Toolbar scenes. Elsewhere the enclosing
    /// stack's navigation bar carries the title and the actions.
    func ehPushedPageHeader<Actions: View>(_ title: String,
                                           @ViewBuilder actions: () -> Actions) -> some View {
        modifier(EhPushedPageHeader(title: title, actions: actions()))
    }

    func ehPushedPageHeader(_ title: String) -> some View {
        ehPushedPageHeader(title) { EmptyView() }
    }
}

private struct EhPushedPageHeader<Actions: View>: ViewModifier {
    let title: String
    let actions: Actions
    #if os(iOS)
    @Environment(\.ehSceneChrome) private var sceneChrome
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if sceneChrome != nil {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .top, spacing: 0) {
                    EhPageHeader(title: title) { actions }
                }
                .background(EhColor.windowBackground)
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar { ToolbarItemGroup(placement: .primaryAction) { actions } }
        }
        #else
        content
            .navigationTitle(title)
            .toolbar { ToolbarItemGroup(placement: .primaryAction) { actions } }
        #endif
    }
}

extension View {
    /// Pushes `item` in the enclosing `NavigationStack`. In the iOS shell pages have no stack
    /// (they open scene pages instead), so nothing is registered there.
    func ehStackDestination<Item: Hashable, Destination: View>(
        item: Binding<Item?>, @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        modifier(EhStackDestination(item: item, destination: destination))
    }

    /// Shows the gallery set into `item`: as a scene page in the iOS shell (the item is
    /// cleared once handed over), else pushed in the enclosing stack.
    func ehGalleryDestination(item: Binding<WorkspaceGalleryDestination?>) -> some View {
        modifier(EhGalleryDestination(item: item))
    }
}

private struct EhStackDestination<Item: Hashable, Destination: View>: ViewModifier {
    @Binding var item: Item?
    let destination: (Item) -> Destination
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if sceneNavigation != nil {
            content
        } else {
            content.navigationDestination(item: $item, destination: destination)
        }
        #else
        content.navigationDestination(item: $item, destination: destination)
        #endif
    }
}

private struct EhGalleryDestination: ViewModifier {
    @Binding var item: WorkspaceGalleryDestination?
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if let sceneNavigation {
            content.onChange(of: item, initial: true) { _, destination in
                guard let destination else { return }
                item = nil
                sceneNavigation.openGallery(destination)
            }
        } else {
            content.navigationDestination(item: $item) { AnyView($0.view()) }
        }
        #else
        content.navigationDestination(item: $item) { AnyView($0.view()) }
        #endif
    }
}
