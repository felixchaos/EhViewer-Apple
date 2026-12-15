#if os(iOS)
import SwiftUI

/// A page pushed onto the window's scene stack, like Android's `startScene`: gallery detail
/// and the pages detail opens (metadata, previews, comments, related searches, cover search).
///
/// The layer that holds it shows only this page, and the page draws its own header
/// (docs/ios-shell-architecture.md). Pages never push these inside a `NavigationStack` of
/// their own while they are in the shell.
struct EhScenePage {
    /// Pages one flow opens on top of each other (sign-in and its web / cookie pages), which
    /// the flow closes together (`EhSceneNavigation.closeGroup`).
    var group: String?
    /// The scene has no left drawer (Android `needShowLeftDrawer()` false), so the leading edge
    /// does not open it there.
    var locksLeftDrawer = false
    /// What the page is, for the diagnostics' hitch profile.
    let kind: String
    let make: @MainActor () -> AnyView

    init(kind: String = "page", group: String? = nil, locksLeftDrawer: Bool = false, make: @escaping @MainActor () -> AnyView) {
        self.kind = kind
        self.group = group
        self.locksLeftDrawer = locksLeftDrawer
        self.make = make
    }

    static func gallery(_ destination: WorkspaceGalleryDestination) -> EhScenePage {
        EhScenePage(kind: "detail") { AnyView(destination.view()) }
    }

    /// An Android activity opened over the app (sign-in, tag selector, the drawer's editors,
    /// diagnostics): a full-window scene with the Toolbar's back arrow, a rightward swipe going
    /// back, and the status bar strip, like every other scene. It has no left drawer, so the
    /// leading edge goes back there too.
    static func activity<Content: View>(group: String? = nil,
                                        @ViewBuilder _ content: @escaping @MainActor () -> Content) -> EhScenePage {
        let name = String(describing: Content.self).prefix { $0 != "<" }.prefix(40)
        return EhScenePage(kind: "activity " + name, group: group, locksLeftDrawer: true) {
            AnyView(EhSceneActivity(content: content))
        }
    }
}

/// Names an activity scene for UI tests while it is the top scene, like `ehToolbarActivity`.
private struct EhSceneActivity<Content: View>: View {
    let content: () -> Content
    @Environment(\.ehWorkspaceIsActive) private var isActive

    var body: some View {
        content()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(isActive ? "toolbar-activity" : "toolbar-activity-covered")
    }
}

/// Opens scene pages in the layer that shows the calling page. Absent outside the iOS shell.
/// Equal for the layer's lifetime: it carries the layer's one actions object.
struct EhSceneNavigation: Equatable {
    let actions: WorkspaceSceneActions

    func open(_ page: EhScenePage) {
        actions.open(page)
    }

    /// Closes the scenes of `group` on top of the stack, as a flow finishing does.
    func closeGroup(_ group: String) {
        actions.closeGroup(group)
    }

    func openGallery(_ destination: WorkspaceGalleryDestination) {
        open(.gallery(destination))
    }

    static func == (lhs: EhSceneNavigation, rhs: EhSceneNavigation) -> Bool {
        lhs.actions === rhs.actions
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

/// How a Toolbar activity was opened, which decides what its Back closes.
enum EhToolbarActivityPresentation {
    /// Pushed on a navigation stack (the settings screen's, the account page's): Back pops it.
    case pushed
    /// The first screen of an activity over the whole window (`EhWindowActivity`): Back closes it.
    case window(close: () -> Void)
}

#if os(iOS)
/// An activity over the whole window, as settings is: its own stack, whose first screen is
/// `content` with the Toolbar activity's chrome, Back on it closing the activity. The drawer's
/// header opens sign-in and its picture editors this way.
struct EhWindowActivity<Content: View>: View {
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            content().ehToolbarActivity(.window(close: close))
        }
        .ehWindowOverlayHost()
        .background(EhColor.windowBackground.ignoresSafeArea())
    }
}

/// A page that cannot go back right now (sign-in while it signs in) turns off the window
/// activity's edge swipe.
struct EhActivityBackBlockedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

extension View {
    /// An Android `ToolbarActivity` (BlackListActivity, FilterActivity, HostsActivity,
    /// MyTagsActivity, LicenseActivity, TagSelectorActivity…) or a screen iOS adds in its place:
    /// the standard Toolbar (`scene_toolbar.xml`, `toolbarColor` with white title and icons)
    /// under the `colorPrimaryDark` status bar, never the system navigation bar.
    ///
    /// The page draws its one header with `ehPushedPageHeader(title) { actions }`; this gives that
    /// header Android's navigation icon, a back arrow doing what Up/Back does there (finish the
    /// activity), and routes the leading-edge swipe to the same Back.
    func ehToolbarActivity(_ presentation: EhToolbarActivityPresentation = .pushed) -> some View {
        modifier(EhToolbarActivity(presentation: presentation))
    }
}

private struct EhToolbarActivity: ViewModifier {
    let presentation: EhToolbarActivityPresentation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ehWorkspaceIsActive) private var isActive
    #if os(iOS)
    /// The header's Back, one object for the activity's lifetime so its chrome stays equal.
    @State private var chromeActions = EhActivityChromeActions()
    #endif

    private func back() {
        switch presentation {
        case .pushed: dismiss()
        case .window(let close): close()
        }
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        let _ = chromeActions.setBack(back)
        content
            // The header's back arrow (`EhSceneNavigationButton`, toolbar mode) finishes the
            // activity; an activity has no drawer.
            .environment(\.ehSceneChrome, EhSceneChrome(isPushed: true, actions: chromeActions))
            .environment(\.ehSceneCanGoBack, true)
            .overlay(alignment: .top) { EhStatusBarStrip() }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(EhToolbarActivityEdgeBack(presentation: presentation, back: back))
            .accessibilityElement(children: .contain)
            // UI tests find the activity on top by this (XCTest also lists covered screens).
            .accessibilityIdentifier(isActive ? "toolbar-activity" : "toolbar-activity-covered")
            .accessibilityAction(.escape, back)
        #else
        content
        #endif
    }
}

#if os(iOS)
/// A Toolbar activity's chrome: Back finishes the activity (the latest `back` its modifier
/// handed over); there is no drawer.
private final class EhActivityChromeActions: EhSceneChromeActions {
    private var back: () -> Void = {}
    func setBack(_ back: @escaping () -> Void) { self.back = back }
    func goBack() { back() }
    func openDrawer() {}
}

/// The leading-edge swipe goes Back like the toolbar's arrow: UIKit's own interactive pop on a
/// stack (kept alive although the navigation bar is hidden), the shared edge gesture on the first
/// screen of a window activity.
private struct EhToolbarActivityEdgeBack: ViewModifier {
    let presentation: EhToolbarActivityPresentation
    let back: () -> Void
    @State private var blocked = false

    func body(content: Content) -> some View {
        switch presentation {
        case .pushed:
            content.enableEdgeSwipeBack(true)
        case .window:
            content
                .onPreferenceChange(EhActivityBackBlockedKey.self) { blocked = $0 }
                .background {
                    LeadingEdgeBackBridge(enabled: !blocked, onFinish: { commit, _ in
                        if commit && !blocked { back() }
                    })
                    .allowsHitTesting(false)
                }
        }
    }
}
#endif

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

extension View {
    /// Opens an Android activity over the app: a full-window scene in the iOS shell (the item is
    /// cleared once handed over), else pushed as a Toolbar activity on the enclosing stack (the
    /// settings screen's, sign-in's). Never a sheet, which on iPad would be a form sheet. macOS
    /// keeps its sheet.
    func ehActivity<Item: Hashable, Destination: View>(
        item: Binding<Item?>, group: String? = nil, @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        modifier(EhActivityPresenter(item: item, group: group, destination: destination))
    }

    func ehActivity<Destination: View>(isPresented: Binding<Bool>, group: String? = nil,
                                       @ViewBuilder destination: @escaping () -> Destination) -> some View {
        ehActivity(item: Binding<Bool?>(get: { isPresented.wrappedValue ? true : nil },
                                        set: { isPresented.wrappedValue = $0 ?? false }),
                   group: group) { _ in destination() }
    }
}

private struct EhActivityPresenter<Item: Hashable, Destination: View>: ViewModifier {
    @Binding var item: Item?
    let group: String?
    let destination: (Item) -> Destination
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if let sceneNavigation {
            content.onChange(of: item, initial: true) { _, value in
                guard let value else { return }
                item = nil
                let destination = self.destination
                sceneNavigation.open(.activity(group: group) { destination(value) })
            }
        } else {
            content.navigationDestination(item: $item) { destination($0).ehToolbarActivity(.pushed) }
        }
        #else
        content.sheet(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } })) {
            if let item { EhMacActivitySheet { destination(item) } }
        }
        #endif
    }
}

#if os(macOS)
/// macOS keeps a sheet for an activity, with its own stack and a close button.
private struct EhMacActivitySheet<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content().toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        .frame(minWidth: 480, minHeight: 520)
    }
}
#endif

/// Finishes the activity a page is in, as its Toolbar's back arrow does: pops its scene in the
/// iOS shell, pops it off the enclosing stack, or closes its macOS sheet.
@MainActor
struct EhFinishActivity: DynamicProperty {
    #if os(iOS)
    @Environment(\.ehSceneChrome) private var chrome
    #endif
    @Environment(\.dismiss) private var dismiss

    func callAsFunction() {
        #if os(iOS)
        if let chrome {
            chrome.goBack()
            return
        }
        #endif
        dismiss()
    }
}
