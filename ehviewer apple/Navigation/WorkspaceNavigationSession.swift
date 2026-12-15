import Foundation
import Observation

/// One window owns one stack. Views can observe retained layers, but cannot
/// replace or pop the array themselves.
@MainActor @Observable
final class WorkspaceNavigationSession {
    enum BackTarget: Equatable {
        case drawer(UUID), local(UUID), layer(UUID)
    }

    /// The top layer names the hitch profiler's context (`EhDiagnostics.setHitchContext`).
    private(set) var layers: [WorkspaceLayer] {
        didSet { EhDiagnostics.setHitchContext(active.hitchContext) }
    }
    private(set) var outgoingLayer: UUID?
    private var drawerPresentation: UUID?
    var isDrawerPresented: Bool { drawerPresentation != nil }
    @ObservationIgnored private let launchPage: () -> Int

    init(launchPage: @escaping () -> Int) {
        self.launchPage = launchPage
        layers = [WorkspaceLayer(launchPage: launchPage())]
        EhDiagnostics.setHitchContext(active.hitchContext)
    }

    var active: WorkspaceLayer { layers[layers.count - 1] }

    var backTarget: BackTarget? {
        if let drawerPresentation { return .drawer(drawerPresentation) }
        guard layers.count > 1 else { return nil }
        #if os(iOS)
        if active.hasLocalBack { return .local(active.id) }
        #endif
        return active.canGoBack ? .layer(active.id) : nil
    }

    #if os(iOS)
    /// What a rightward drag in the shell does.
    enum LeadingSwipeAction: Equatable {
        case back(BackTarget), openDrawer
    }

    /// The one decision for a rightward drag, made when it begins, from where it began. From the
    /// leading edge strip it opens the left drawer wherever the top scene leaves it unlocked, as
    /// DrawerLayout's edge does on Android, pushed scene or not; where the drawer is locked it is a
    /// rightward swipe like any other. From anywhere else in the scene it goes Back (the iPad has no
    /// Back key) where there is a Back target, and does nothing at the root. The open drawer is
    /// closed by Back from its edge only. With the right drawer out, that drawer's own drag takes a
    /// drag begun in the scene (DragHelperCallback.clampViewPositionHorizontal).
    func leadingSwipeAction(fromEdge: Bool) -> LeadingSwipeAction? {
        if let drawerPresentation { return fromEdge ? .back(.drawer(drawerPresentation)) : nil }
        if fromEdge && isDrawerDragUnlocked { return .openDrawer }
        if !fromEdge && active.showsRightDrawer { return nil }
        return backTarget.map { .back($0) }
    }

    /// BaseScene.setDrawerLockMode(LOCK_MODE_LOCKED_CLOSED, LEFT) as the scenes call it: choice
    /// mode (DownloadsScene, FavoritesScene) and a page still pushed in the layer's own stack
    /// leave `canGoBack` false; an expanded FAB, a search state or the open right drawer are the
    /// page's own Back (`hasLocalBack`), and a scene with those up keeps the left drawer shut
    /// (GalleryListScene.onExpand, onStateChange). With the right drawer out, DrawerLayout moves
    /// that one with any drag (DragHelperCallback.clampViewPositionHorizontal). An activity
    /// (sign-in and its web and cookie pages, the tag selector, the drawer's editors) has no left
    /// drawer: `needShowLeftDrawer()` is false for SignInScene, CookieSignInScene and
    /// WebViewSignInScene, and the others are activities of their own.
    private var isDrawerDragUnlocked: Bool {
        drawerPresentation == nil && active.canGoBack && !active.hasLocalBack && !active.showsRightDrawer
            && !active.locksLeftDrawer
    }
    #endif

    /// A gesture commits only to the route it started on. Cancelling a
    /// gesture never invokes this method, and an obsolete target is ignored.
    @discardableResult
    func commitBack(_ target: BackTarget) -> Bool {
        guard backTarget == target else { return false }
        switch target {
        case .drawer:
            drawerPresentation = nil
        case .local:
            #if os(iOS)
            active.backRequest = UUID()
            #else
            return false
            #endif
        case .layer:
            layers.removeLast()
        }
        return true
    }

    func setDrawerPresented(_ presented: Bool) {
        if presented { drawerPresentation = drawerPresentation ?? UUID() }
        else { drawerPresentation = nil }
    }

    func replaceRoot(with destination: MainTab) {
        outgoingLayer = nil
        layers = [WorkspaceLayer(rootDestination: destination, launchPage: launchPage())]
    }

    /// Android launch modes (MainActivity.java:183-194): Favorites and Downloads are single-task,
    /// so an instance anywhere in the stack, the launch page included, comes back and the scenes
    /// above it close. History is single-top: the drawer only reaches it from another scene, so
    /// it is pushed again.
    func openDrawerVisit(_ destination: MainTab) {
        outgoingLayer = nil
        if destination != .history, let index = layers.lastIndex(where: { $0.shownDestination == destination }) {
            layers[index].navigation.selectFromSidebar(destination)
            layers.removeSubrange((index + 1)..<layers.count)
        } else {
            layers.append(WorkspaceLayer(drawerVisit: destination, launchPage: launchPage()))
        }
    }

    func openDownloadNotification(_ destination: DownloadNotificationDestination) {
        outgoingLayer = nil
        let visit = WorkspaceLayer(drawerVisit: .downloads, downloadNotification: destination, launchPage: launchPage())
        if active.downloadNotification != nil {
            layers[layers.count - 1] = visit
        } else {
            layers.append(visit)
        }
    }

    func push(_ route: TagWorkspaceRoute, keepingDepartureVisible: Bool = false) {
        outgoingLayer = keepingDepartureVisible ? active.id : nil
        layers.append(WorkspaceLayer(route: route, launchPage: launchPage()))
    }

    #if os(iOS)
    /// Android `startScene` for detail and its pages. The drawer keeps showing the
    /// destination of the layer the page was opened from.
    func push(_ page: EhScenePage) {
        outgoingLayer = nil
        layers.append(WorkspaceLayer(page: page, inheriting: active.navigation, launchPage: launchPage()))
    }

    /// A flow finishing (sign-in) closes its scenes on top of the stack together.
    func closePages(group: String) {
        outgoingLayer = nil
        while layers.count > 1, active.page?.group == group {
            layers.removeLast()
        }
    }
    #endif

    func finishTransition(from departure: UUID) {
        if outgoingLayer == departure { outgoingLayer = nil }
    }
}

@MainActor @Observable
final class WorkspaceLayer: Identifiable {
    let id = UUID()
    let route: TagWorkspaceRoute?
    let entryTab: MainTab?
    let drawerVisit: MainTab?
    let downloadNotification: DownloadNotificationDestination?
    #if os(iOS)
    /// Set for a scene page (detail and its pages); the layer then shows only this page.
    private(set) var page: EhScenePage?
    #endif
    var navigation: MainTabNavigation
    /// The drawer destination this layer shows as a scene of its own: the launch page or a
    /// drawer visit. Tag workspaces and scene pages show something else.
    var shownDestination: MainTab? {
        guard route == nil else { return nil }
        #if os(iOS)
        guard page == nil else { return nil }
        #endif
        return drawerVisit ?? navigation.sidebarSelection
    }
    /// What this layer shows, as a short tag for the diagnostics' hitch profile.
    var hitchContext: String {
        #if os(iOS)
        if let page { return page.kind }
        #endif
        if route != nil { return "tag list" }
        switch shownDestination {
        case .home: return "home"
        case .subscription: return "subscription"
        case .popular: return "popular"
        case .toplist: return "toplist"
        case .favorites: return "favorites"
        case .downloads: return "downloads"
        case .history: return "history"
        case .settings: return "settings"
        case .more: return "more"
        case .profile: return "profile"
        case nil: return "?"
        }
    }
    var canGoBack = true
    var hasBackAction: Bool {
        #if os(iOS)
        canGoBack || hasLocalBack
        #else
        canGoBack
        #endif
    }
    #if os(iOS)
    var homeReselect: UUID?
    var hasLocalBack = false
    /// The layer shows a scene with no left drawer (`EhScenePage.locksLeftDrawer`).
    var locksLeftDrawer: Bool { page?.locksLeftDrawer ?? false }
    /// The page's right drawer is open or being dragged.
    var showsRightDrawer = false
    var backRequest: UUID?
    #endif

    #if os(iOS)
    convenience init(page: EhScenePage, inheriting navigation: MainTabNavigation, launchPage: Int) {
        self.init(launchPage: launchPage)
        self.page = page
        self.navigation = navigation
    }
    #endif

    init(route: TagWorkspaceRoute? = nil, rootDestination: MainTab? = nil, drawerVisit: MainTab? = nil,
         downloadNotification: DownloadNotificationDestination? = nil, launchPage: Int) {
        self.route = route
        self.drawerVisit = drawerVisit
        self.downloadNotification = downloadNotification
        #if os(macOS)
        var initialNavigation = MainTabNavigation(launchPage: launchPage, usesHomeBrowseContainer: false)
        #else
        var initialNavigation = MainTabNavigation(launchPage: launchPage)
        #endif
        if route != nil {
            // A tag opens a gallery list (GalleryDetailScene.onTagClick → GalleryListScene).
            initialNavigation.select(.home)
            entryTab = initialNavigation.selection
        } else {
            if let destination = rootDestination ?? drawerVisit {
                initialNavigation.selectFromSidebar(destination)
            }
            entryTab = nil
        }
        navigation = initialNavigation
    }
}

