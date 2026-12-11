import Foundation
import Observation

/// One window owns one stack. Views can observe retained layers, but cannot
/// replace or pop the array themselves.
@MainActor @Observable
final class WorkspaceNavigationSession {
    enum BackTarget: Equatable {
        case drawer(UUID), local(UUID), layer(UUID)
    }

    private(set) var layers: [WorkspaceLayer]
    private(set) var outgoingLayer: UUID?
    private var drawerPresentation: UUID?
    var isDrawerPresented: Bool { drawerPresentation != nil }
    @ObservationIgnored private let launchPage: () -> Int

    init(launchPage: @escaping () -> Int) {
        self.launchPage = launchPage
        layers = [WorkspaceLayer(launchPage: launchPage())]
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
        if let route {
            let initial: MainTab
            switch route.origin.scope {
            case .cloudFavorites, .localFavorites, .allFavorites: initial = .favorites
            case .history: initial = .history
            case .downloads: initial = .downloads
            case .watched: initial = .subscription
            case .loadedPopular: initial = .popular
            case .loadedToplist: initial = .toplist
            case .browse: initial = .home
            }
            initialNavigation.select(initial)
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

