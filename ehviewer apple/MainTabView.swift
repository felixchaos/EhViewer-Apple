//
//  MainTabView.swift
//  ehviewer apple
//
//  主导航: TabView (iOS) / 三栏 NavigationSplitView (macOS)
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings

private struct EhWorkspaceBatchSelectionKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    func ehWorkspaceBatchSelection(_ selecting: Bool) -> some View {
        preference(key: EhWorkspaceBatchSelectionKey.self, value: selecting)
    }
}

#if os(iOS)
private struct EhWorkspaceLocalBackKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct EhWorkspaceBackRequestKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var ehWorkspaceBackRequest: UUID? {
        get { self[EhWorkspaceBackRequestKey.self] }
        set { self[EhWorkspaceBackRequestKey.self] = newValue }
    }
}

extension View {
    func ehWorkspaceLocalBack(_ available: Bool) -> some View {
        preference(key: EhWorkspaceLocalBackKey.self, value: available)
    }

    /// The scene's right drawer is open or being dragged open (`RightDrawerModifier`).
    func ehWorkspaceRightDrawerShown(_ shown: Bool) -> some View {
        preference(key: EhWorkspaceRightDrawerKey.self, value: shown)
    }
}

private struct EhWorkspaceSceneCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Something of the shell's lies over the top scene: the left drawer (open or being dragged),
    /// a reader, settings or a drawer activity. The scene's right drawer then takes no touch from
    /// the window (DrawerLayout moves only the drawer that is out). Not a dialog: that is no view
    /// state, and `DrawerDragInput` asks the window layer for it when a touch begins.
    var ehWorkspaceSceneCovered: Bool {
        get { self[EhWorkspaceSceneCoveredKey.self] }
        set { self[EhWorkspaceSceneCoveredKey.self] = newValue }
    }
}

private struct EhWorkspaceRightDrawerKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
#endif

/// Window-local stack. A push keeps the previous shell mounted with the
/// same identity so it can restore its exact tab, scroll and detail state.
struct MainTabView: View {
    typealias Tab = MainTab
    var clipboardInbox: WindowClipboardInbox? = nil
    @State private var navigation = WorkspaceNavigationSession(launchPage: { AppSettings.shared.launchPage })
    @Environment(\.ehAppearance) private var appearance
    @Environment(\.colorScheme) private var visibleScheme
    private let notificationInbox = DownloadNotificationInbox.shared
    @State private var notificationWindow = WorkspaceNativeWindowSource()
    /// startDownload's label dialog, while it asks. It is a window dialog: the workspace
    /// stays as it is underneath.
    @State private var downloadLabelRequest: DownloadStartRequest?
    /// Scene slides in flight (push, pop). See `ehSceneIsSettled`.
    @State private var sceneMotions = 0
    /// Each layer's actions object (`WorkspaceSceneActions`) and the handlers behind them.
    @State private var sceneHost = WorkspaceSceneHost()
    #if os(macOS)
    /// An archive opened from another app (IncomingArchive), read in the reader's sheet.
    @State private var incomingReader: ReaderLaunch?
    #endif
    #if os(iOS)
    /// GalleryActivity over this window: every reader entry point opens here (`ReaderLayer`).
    @State private var readerLayer = ReaderLayer()
    /// The rightward drag in flight: what it began as, Back or the drawer.
    @State private var leadingDrag: LeadingDrag?
    /// The left drawer's finger drag. Only the drawer's slide reads its progress.
    @State private var drawerDrag = LeftDrawerDrag()
    @State private var drawerBackEdge: CGFloat?
    /// The window layer's presenter. The shell owns it to ask, when a rightward drag begins,
    /// whether a dialog or popup menu is up (`isModalShown`, which is not observed: as view state,
    /// every dialog shown or dismissed ran the shell's body again, and afterwards a control the
    /// body draws itself (the fixture's 测试通知) was listed as one window-sized element, so a tap
    /// on it landed mid-window).
    @State private var windowDialogs = EhDialogPresenter()
    @State private var isDrawerSettingsPresented = false
    @State private var drawerActivity: DrawerActivity?
    @State private var drawerQuota = DrawerImageQuota()
    @AppStorage("show_eh_limits") private var showDrawerQuota = true
    private var accountProfile: AccountProfileStore { .shared }
    private var drawerBackdrop: DrawerBackdrop { .shared }
    #if os(iOS)
    /// The status bar height over the drawer: its header picture reaches up under it.
    @State private var drawerTopInset: CGFloat = 0
    #endif
    #endif
    private var isReaderPresented: Bool {
        #if os(iOS)
        readerLayer.current != nil
        #else
        false
        #endif
    }
    @Environment(\.ehWindowMetrics) private var windowMetrics

    private var active: WorkspaceLayer { navigation.active }

    private var canOpenDownloadNotification: Bool {
        #if os(iOS)
        !isReaderPresented && !isDrawerSettingsPresented && drawerActivity == nil
            && downloadLabelRequest == nil
        #else
        downloadLabelRequest == nil
        #endif
    }

    private func canDeliverClipboard(to workspace: WorkspaceLayer) -> Bool {
        guard active.id == workspace.id, canOpenDownloadNotification else { return false }
        #if os(iOS)
        return !navigation.isDrawerPresented
        #else
        return true
        #endif
    }

    private func openIncomingArchive() {
        guard let url = IncomingArchiveInbox.shared.take() else { return }
        Task {
            guard let gallery = await LocalArchiveImport.prepare(url) else { return }
            #if os(iOS)
            setDrawerPresented(false, by: "incoming archive")
            // A new file replaces whatever the reader shows.
            readerLayer.open(ReaderLaunch(gallery: gallery))
            #else
            incomingReader = ReaderLaunch(gallery: gallery)
            #endif
        }
    }

    private func openDownloadNotification() {
        guard let window = notificationWindow.context,
              let destination = notificationInbox.take(for: window, isReady: canOpenDownloadNotification)
        else { return }
        navigation.openDownloadNotification(destination)
        #if os(iOS)
        setDrawerPresented(false, by: "download notification")
        #endif
    }

    var body: some View {
        let _ = EhBodyCounter.count("MainTabView")
        let _ = sceneHost.update(sceneHandlers, layers: navigation.layers.map(\.id))
        workspaceSurface
            .background {
                WorkspaceNativeWindowProbe { window in
                    notificationWindow.window = window
                    openDownloadNotification()
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onReceive(WorkspaceNativeWindowSource.updates) { _ in openDownloadNotification() }
            .onChange(of: notificationInbox.pending, initial: true) { openDownloadNotification() }
            .onChange(of: canOpenDownloadNotification) { openDownloadNotification() }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            .overlay(alignment: .topTrailing) {
                if EhOfflineUIFixture.downloadNotificationTrigger {
                    Button("测试通知") {
                        let scenario = ProcessInfo.processInfo.environment["EH_FIXTURE_DOWNLOAD_NOTIFICATION"]
                        if scenario == "targeted-warm" {
                            guard let sceneID = notificationWindow.context?.sceneID else { return }
                            notificationInbox.receive(category: "DOWNLOADING",
                                userInfo: ["gid": EhOfflineUIFixture.downloadNotificationGID], targetSceneID: sceneID)
                        } else {
                            notificationInbox.receive(category: "DOWNLOADING",
                                userInfo: ["gid": EhOfflineUIFixture.downloadNotificationGID])
                        }
                    }
                    .accessibilityIdentifier("offline-download-notification-trigger")
                }
                // Only over the open drawer, where tests switch accounts: elsewhere these
                // would sit on the trailing actions of every page header.
                if EhOfflineUIFixture.drawerAccounts && navigation.isDrawerPresented {
                    VStack {
                        Button("测试 A") { EhOfflineUIFixture.switchDrawerMember("970021") }
                        Button("测试 B") { EhOfflineUIFixture.switchDrawerMember("970022") }
                        Button("测试访客") { EhOfflineUIFixture.switchDrawerMember(nil) }
                        Button("测试头像") { EhOfflineUIFixture.setDrawerFixtureAvatar() }
                    }
                    .buttonStyle(.bordered)
                }
                if EhOfflineUIFixture.detailCardWidthFixture {
                    Button("导入测试设置") {
                        _ = try? SettingsBackup.restoreAppJSON(Data(#"{"detail_card_width":0}"#.utf8))
                    }
                    .accessibilityIdentifier("offline-restore-detail-card-width")
                }
            }
            .overlay(alignment: .bottomLeading) { EhFixtureProbe() }
            .onAppear {
                EhFixtureAutoNavigate.shell = .init(back: { popWorkspace() },
                                                    setDrawer: { setDrawerPresented($0, by: "fixture") },
                                                    holdDrawer: { share in
                    let id = DrawerDragID.token(UUID())
                    receiveDrawerDrag(.begin(0), from: .leadingEdge, id: id)
                    receiveDrawerDrag(.move(windowMetrics.navigationDrawerWidth * share), from: .leadingEdge, id: id)
                })
                EhFixtureAutoNavigate.holdDrawerIfAsked()
            }
            #endif
            #if os(iOS)
            .ehLightStatusBar()
            .onChange(of: showDrawerQuota) {
                if !showDrawerQuota { drawerQuota.invalidate() }
                else if navigation.isDrawerPresented { refreshDrawerQuota() }
            }
            .onChange(of: accountProfile.memberID) {
                // Sign-in and the avatar editor belong to the account that opened them.
                if drawerActivity != .backdrop { drawerActivity = nil }
                closeScenes("sign-in")
                if navigation.isDrawerPresented { refreshDrawerQuota() }
                else { drawerQuota.invalidate() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
                accountProfile.synchronize()
                drawerQuota.invalidate()
                if navigation.isDrawerPresented { refreshDrawerQuota() }
            }
            .allowsHitTesting(!isReaderPresented && !isDrawerSettingsPresented && drawerActivity == nil)
            .accessibilityHidden(isReaderPresented || isDrawerSettingsPresented || drawerActivity != nil)
            .overlay {
                if isDrawerSettingsPresented {
                    SettingsView { isDrawerSettingsPresented = false }
                }
            }
            // The drawer header's activities cover the window like settings, and Back returns
            // to the drawer they were opened from, as an Android activity started over it does.
            .overlay {
                if let drawerActivity {
                    EhWindowActivity(close: { self.drawerActivity = nil }) {
                        drawerActivityContent(drawerActivity)
                    }
                    .id(drawerActivity)
                }
            }
            // The reader covers the workspace and its chrome without changing
            // their safe-area layout or the last scroll-driven chrome state.
            .overlay {
                if let entry = readerLayer.current {
                    entry.launch.reader(onRequestClose: { readerLayer.close(entry.id) })
                        // Accessibility hit-tests the later element first and orders by sort
                        // priority, not by drawing order. The covered scenes stay listed (XCTest
                        // lists hidden SwiftUI elements), so the reader must sort after every
                        // scene layer, or a touch on its page reaches the list underneath.
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(-Double(navigation.layers.count + 1))
                }
            }
            // For every page, settings and the drawer's activities: `ehReaderModal` opens here.
            .environment(\.ehReaderLayer, readerLayer)
            #endif
            // EhApplication.showEventPane: over whatever is on screen when the pane arrives.
            .ehWindowOverlay(isPresented: EhEventPane.shared.current != nil) {
                if let pane = EhEventPane.shared.current {
                    EhEventPaneDialog(pane: pane).id(pane.id)
                }
            }
            // Dialogs, popup menus and guides of every scene, the drawer and settings: over the
            // whole window, status bar and home indicator included (EhWindowOverlay).
            #if os(iOS)
            .ehWindowOverlayHost(presenter: windowDialogs)
            #else
            .ehWindowOverlayHost()
            #endif
            // GalleryActivity's ACTION_VIEW: an archive from another app opens in the reader.
            .onChange(of: IncomingArchiveInbox.shared.pending, initial: true) { openIncomingArchive() }
            #if os(macOS)
            .ehReaderModal($incomingReader)
            #endif
            // MainActivity.onCreate → checkCellularNetwork: with 移动网络警告 on, a launch on a
            // mobile network says 正在使用移动网络 once. Android asks nothing when a download starts.
            .task {
                try? await Task.sleep(for: .seconds(1))
                if GalleryActionService.shared.shouldWarnAboutCellular { EhToast.info("正在使用移动网络") }
            }
    }

    private var workspaceSurface: some View {
        GeometryReader { geometry in
            #if os(iOS)
            // Scenes slide in from the right at every width: Android's tablet keeps the
            // phone's scene stack (no split panes), only its metrics change.
            let slides = true
            let drawerOpen = navigation.isDrawerPresented
            #else
            let slides = false
            #endif
            // A scene draws under the window's horizontal insets too, so the slide covers them.
            let distance = slides
                ? geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing : 0
            ZStack {
                ForEach(navigation.layers) { workspace in
                    let current = workspace.id == active.id
                    let actions = sceneHost.actions(for: workspace.id)
                    VStack(spacing: 0) {
                        #if os(macOS)
                        if let route = workspace.route {
                            if current || navigation.outgoingLayer == workspace.id {
                                drawerVisitHeader(route.tags.joined(separator: " "),
                                                  canGoBack: current && workspace.hasBackAction)
                                    .accessibilityHidden(!current)
                            } else {
                                // Match the visible header's layout to keep the
                                // retained list at the same viewport/scroll anchor.
                                Color.clear.frame(height: 44)
                                Divider().hidden()
                            }
                        }
                        if let destination = workspace.drawerVisit {
                            drawerVisitHeader(destination.rawValue, canGoBack: current && workspace.hasBackAction)
                                .accessibilityHidden(!current)
                        }
                        #endif
                        MainTabWorkspace(workspace: workspace, clipboardInbox: clipboardInbox, actions: actions)
                    }
                    .background(EhColor.windowBackground)
                    // A covered scene keeps its layout, as Android keeps the scene's view as it is:
                    // the slide moves only its drawing (`EhSceneSlide`).
                    .modifier(EhSceneSlide(offset: current ? 0 : -distance * 0.26))
                    .opacity(current || navigation.outgoingLayer == workspace.id ? 1 : 0)
                    .zIndex(Double(navigation.layers.firstIndex { $0.id == workspace.id } ?? 0))
                    .allowsHitTesting(current && !isReaderPresented)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!current || isReaderPresented)
                    // SwiftUI orders accessibility by geometry, not zIndex, and hit-tests the
                    // later element first: list the scenes in stack order, as drawn, whatever
                    // size each measures. A departing scene (already off the stack) goes last.
                    .accessibilitySortPriority(-Double(navigation.layers.firstIndex { $0.id == workspace.id }
                                                       ?? navigation.layers.count))
                    // Names the scene's place in the stack. XCTest lists accessibility-hidden
                    // SwiftUI elements, so UI tests find the top scene by this, not by visibility.
                    // A shell-wide surface (download editor, direct reader) covers the top scene too.
                    .accessibilityIdentifier(current && !isReaderPresented
                                             ? "scene-top" : "scene-covered")
                    .ehSuspendTabBarDriver(!current)
                    // What changes (active, settled, Back, clipboard) goes down as small Equatable
                    // values, read only by the views that use them. The actions are the layer's one
                    // long-lived object, so the values carrying them stay equal across the shell's
                    // passes and no scene runs its body again because the shell did.
                    .environment(\.ehWorkspaceIsActive, current)
                    .environment(\.ehWorkspaceCanDeliverClipboard, canDeliverClipboard(to: workspace))
                    #if os(macOS)
                    .environment(\.ehMacWorkspaceCommandGate, MacWorkspaceCommandGate(workspaceID: workspace.id) {
                        active.id == workspace.id
                    })
                    #endif
                    #if os(iOS)
                    .environment(\.ehSceneIsSettled, sceneMotions == 0)
                    .environment(\.ehSceneChrome, EhSceneChrome(
                        isPushed: navigation.layers.first?.id != workspace.id, actions: actions))
                    .environment(\.ehSceneCanGoBack, current && workspace.hasBackAction)
                    .environment(\.ehSceneNavigation, EhSceneNavigation(actions: actions))
                    .environment(\.ehWorkspaceSceneCovered, sceneCovered)
                    #endif
                    .environment(\.ehTagWorkspaceNavigation, TagWorkspaceNavigation(actions: actions))
                    .environment(\.ehDownloadStart, DownloadStartNavigation(actions: actions))
                    .transition(distance > 0 ? AnyTransition(EhSceneSlide.Entry(distance: distance)) : .opacity)
                }
            }
            // Scenes slide within the workspace and stop at the status bar.
            // Letting a collapsed list overflow under the bar changed its scroll inset by the bar's
            // height, and covering the list reset that, so rows jumped after a detail or reader.
            .clipped()
            // The whole stack is one container, so the scenes' stack-order priorities stay among
            // themselves.
            .accessibilityElement(children: .contain)
            .ehWindowOverlay(isPresented: downloadLabelRequest != nil) {
                if let downloadLabelRequest {
                    DownloadLabelDialog(request: downloadLabelRequest) { self.downloadLabelRequest = nil }
                }
            }
            #if os(iOS)
            // Android's drawer layout paints `colorPrimaryDark` under the status bar
            // (MainActivity.setStatusBarColor); the scrim and the drawer go over it.
            .overlay(alignment: .top) { EhStatusBarStrip() }
            .onChange(of: active.id) { _, _ in setDrawerPresented(false, by: "scene change") }
            // A drag never outlives the drawer state it began on.
            .onChange(of: drawerOpen) { drawerDrag.retire() }
            .ehFloatingTabBar(
                items: MainTab.bottomTabs.map {
                    .init(value: $0, title: $0.rawValue, symbol: $0.icon, selectedSymbol: $0.filledIcon)
                },
                selection: Binding(get: { active.navigation.selection }, set: { active.navigation.select($0) }),
                isEnabled: false,
                obscuresControls: drawerOpen,
                onReselect: { tab in
                    if tab == .home { active.homeReselect = UUID() }
                }
            )
            // Overlay the floating tabs as well, without changing their
            // safe-area inset or the retained workspace's scroll position.
            .allowsHitTesting(!drawerOpen)
            .accessibilityHidden(drawerOpen)
            .overlay {
                navigationDrawer(width: windowMetrics.navigationDrawerWidth, isOpen: drawerOpen)
            }
            .background {
                // The window's one rightward drag, from the leading edge strip or from anywhere in
                // the scenes. What it does is decided once, when it begins, from where it began
                // (`leadingSwipe`); every gate is asked then, at touch time, not read here.
                LeadingEdgeBackBridge(
                    enabled: true,
                    // The visible drawer and workspace are sibling overlay
                    // branches, but share one edge route and one viewport.
                    requiresOwnedHit: false,
                    visibleLeadingEdge: drawerOpen ? drawerBackEdge : nil,
                    refusal: { origin in leadingSwipe(from: origin).refusal },
                    onBegin: beginLeadingSwipe,
                    onProgress: { distance in
                        guard let leadingDrag, leadingDrag.action == .openDrawer else { return }
                        receiveDrawerDrag(.move(distance), from: .leadingEdge, id: leadingDrag.id)
                    },
                    onFinish: { commit, _ in finishLeadingSwipe(commitsBack: commit) }
                )
                .allowsHitTesting(false)
            }
            #endif
        }
    }

    #if os(iOS)
    /// One rightward drag: what it does, decided when it began, and its name for the drawer's
    /// drag session.
    private struct LeadingDrag {
        let action: WorkspaceNavigationSession.LeadingSwipeAction
        let id = DrawerDragID.token(UUID())
    }

    /// A reader, settings or a drawer activity lies over the whole window, the left drawer
    /// included, and owns its own touches and Back edge.
    private var windowCovered: Bool {
        isReaderPresented || isDrawerSettingsPresented || drawerActivity != nil || ReaderPresence.shared.isAnyOpen
    }

    /// See `ehWorkspaceSceneCovered`.
    private var sceneCovered: Bool {
        navigation.isDrawerPresented || drawerDrag.isDragging || windowCovered
    }

    /// What a rightward drag from `origin` does now (`WorkspaceNavigationSession.leadingSwipeAction`),
    /// or the gate that refuses it. Asked when a touch begins and again when the drag begins, never
    /// from the body. A reader, settings or a drawer activity over the window owns its own Back
    /// edge. A dialog or popup menu takes the window's touches, as Android's dialog window does: it
    /// keeps the drawer shut and takes a drag begun in the scene; the edge keeps Back under one, as
    /// before. A drag begun in the scene leaves the left drawer's own drag alone.
    private func leadingSwipe(from origin: LeadingSwipeOrigin)
        -> (action: WorkspaceNavigationSession.LeadingSwipeAction?, refusal: String?) {
        if windowCovered { return (nil, "window covered") }
        let dialog = windowDialogs.isModalShown
        switch origin {
        case .edge:
            var action = navigation.leadingSwipeAction(fromEdge: true)
            if action == .openDrawer && dialog { action = navigation.backTarget.map { .back($0) } }
            return (action, action == nil ? (dialog ? "dialog" : "drawer locked, no back") : nil)
        case .content:
            if dialog { return (nil, "dialog") }
            if navigation.isDrawerPresented || drawerDrag.isDragging { return (nil, "left drawer") }
            if active.showsRightDrawer { return (nil, "right drawer") }
            let action = navigation.leadingSwipeAction(fromEdge: false)
            return (action, action == nil ? "no back" : nil)
        }
    }

    private func beginLeadingSwipe(from origin: LeadingSwipeOrigin) {
        let decision = leadingSwipe(from: origin)
        EhDiagnostics.log("leading swipe begin: origin=\(origin) action=\(decision.action.map { "\($0)" } ?? "nothing") "
                          + "refusal=\(decision.refusal ?? "none") pushed=\(navigation.layers.count > 1) "
                          + "reader=\(isReaderPresented) settings=\(isDrawerSettingsPresented) "
                          + "activity=\(drawerActivity != nil) dialog=\(windowDialogs.isModalShown) "
                          + "readerOpen=\(ReaderPresence.shared.isAnyOpen)")
        guard let action = decision.action else { leadingDrag = nil; return }
        let drag = LeadingDrag(action: action)
        leadingDrag = drag
        if action == .openDrawer { receiveDrawerDrag(.begin(0), from: .leadingEdge, id: drag.id) }
    }

    private func finishLeadingSwipe(commitsBack: Bool) {
        guard let began = leadingDrag else { return }
        leadingDrag = nil
        switch began.action {
        case .back(let target):
            EhDiagnostics.log("leading swipe back finish: commit=\(commitsBack) target=\(target)")
            // `commitBack` takes only the target the drag began on.
            guard commitsBack, !windowCovered else { return }
            commitBack(target)
        case .openDrawer:
            // DrawerLayout settles a cancelled drag as it settles a released one.
            receiveDrawerDrag(.release(drawerDrag.distance ?? 0), from: .leadingEdge, id: began.id)
        }
    }

    /// Every finger drag of the left drawer: the leading edge opening it, a drag over the open
    /// drawer closing it. The drag's progress stays in `drawerDrag`; only a settled release
    /// changes the shell's state.
    private func receiveDrawerDrag(_ phase: DrawerDragPhase, from source: DrawerDragSource, id: DrawerDragID) {
        let width = windowMetrics.navigationDrawerWidth
        let isOpen = navigation.isDrawerPresented
        // Opening needs the drawer unlocked now as when the drag began; an open drawer always
        // closes (only LOCK_MODE_LOCKED_OPEN would keep it, and no scene sets that).
        let allowed = !source.opens || leadingSwipe(from: .edge).action == .openDrawer
        switch phase {
        case .begin:
            _ = drawerDrag.receive(phase, from: source, id: id, allowed: allowed, isOpen: isOpen, width: width)
            EhDiagnostics.log("left drawer drag begin: source=\(source) open=\(isOpen) "
                              + "taken=\(drawerDrag.isDragging) width=\(Int(width))")
        case .move:
            _ = drawerDrag.receive(phase, from: source, id: id, allowed: allowed, isOpen: isOpen, width: width)
        case .release(let distance):
            guard drawerDrag.isDragging else { return }
            // Back to where the drag found it in the full 300 ms, on to the other state in the
            // share of the width left (DrawerLayout.onTouchEvent).
            let settle = DrawerMotion.settle(shown: drawerDrag.fraction(isOpen: isOpen), from: isOpen,
                                             to: drawerDrag.settlesOpen(after: distance, isOpen: isOpen))
            withAnimation(settle) {
                if let next = drawerDrag.receive(phase, from: source, id: id, allowed: allowed,
                                                 isOpen: isOpen, width: width) {
                    applyDrawerPresented(next, by: source == .leadingEdge ? "edge drag" : "drag")
                }
            }
            EhDiagnostics.log("left drawer drag release: source=\(source) distance=\(Int(distance)) "
                              + "width=\(Int(width)) settled=\(navigation.isDrawerPresented ? "open" : "closed")")
        case .cancel:
            guard drawerDrag.isDragging else { return }
            withAnimation(DrawerMotion.animation()) {
                _ = drawerDrag.receive(phase, from: source, id: id, allowed: allowed, isOpen: isOpen, width: width)
            }
            EhDiagnostics.log("left drawer drag cancelled: source=\(source) open=\(isOpen)")
        }
    }

    private func navigationDrawer(width: CGFloat, isOpen: Bool) -> some View {
        LeftDrawerLayer(
            drag: drawerDrag, isOpen: isOpen, width: width, takesTouches: !windowCovered,
            onGeometry: { top, leading in
                if drawerTopInset != top { drawerTopInset = top }
                if drawerBackEdge != leading { drawerBackEdge = leading }
            },
            onScrimTap: { setDrawerPresented(false, by: "scrim") },
            onEscape: { popWorkspace() },
            onCloseDrag: { id, phase in receiveDrawerDrag(phase, from: .leftDrawer, id: id) }
        ) {
            adaptiveSidebar(width: width)
        }
    }

    /// Opens or closes the left drawer with DrawerLayout's slide.
    private func setDrawerPresented(_ presented: Bool, by cause: String) {
        withAnimation(DrawerMotion.animation()) { applyDrawerPresented(presented, by: cause) }
    }

    private func applyDrawerPresented(_ presented: Bool, by cause: String) {
        let changes = presented != navigation.isDrawerPresented
        navigation.setDrawerPresented(presented)
        if !presented { drawerBackEdge = nil }
        if changes { EhDiagnostics.log("left drawer \(presented ? "opened" : "closed") by \(cause)") }
    }

    private func refreshDrawerQuota(force: Bool = false) {
        guard showDrawerQuota else { return }
        accountProfile.synchronize()
        drawerQuota.refresh(member: accountProfile.memberID, force: force, currentMember: {
            let profile = AccountProfileStore.shared
            profile.synchronize()
            return profile.memberID
        }, fetch: {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.enabled { return await EhOfflineUIFixture.drawerQuotaResponse() }
            #endif
            return try? await EhAPI.shared.getHomeDetail()
        })
    }

    private func adaptiveSidebar(width: CGFloat) -> some View {
        let sidebarSelection = active.navigation.sidebarSelection
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    drawerAccountHeader
                    // NavigationView's menu starts 8dp under the header.
                    VStack(spacing: 0) {
                        ForEach(Tab.androidDrawerTabs, id: \.self) { tab in
                            drawerRow(tab, selected: sidebarSelection == tab)
                        }
                    }
                    .padding(.top, 8)
                }
            }
            // The header picture draws above the scroll view, under the status bar.
            .scrollClipDisabled()
            .accessibilityIdentifier("adaptive-tab-sidebar")
            if showDrawerQuota && accountProfile.isSignedIn {
                DrawerImageQuotaView(state: drawerQuota) { refreshDrawerQuota(force: true) }
            }
            // The switch-theme strip: a plain TextView (14sp) naming the current theme,
            // `colorAccent` on white in light and `colorPrimary` on the window colour in dark
            // and black (both what `accent` resolves to), at least 48 high
            // (activity_main.xml, MainActivity.java:419-431, getThemeText).
            Button {
                AppSettings.shared.theme = appearance.drawerSuccessor(visibleScheme: visibleScheme).rawValue
            } label: {
                Text(drawerThemeText)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.accent)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("android-navigation-theme")
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(EhColor.windowBackground)
        // NavigationView draws under a translucent status bar: the header shows through
        // the system's dim scrim (insetForeground #44000000), not `colorPrimaryDark`.
        .overlay(alignment: .top) {
            Color(white: 0, opacity: 0x44 / 255.0)
                .frame(height: drawerTopInset)
                .offset(y: -drawerTopInset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { refreshDrawerQuota() }
    }

    /// MainActivity.getThemeText: 亮色主题 / 暗色主题 / 黑色主题 for the theme on screen.
    private var drawerThemeText: String {
        switch appearance {
        case .light: "亮色主题"
        case .dark: "暗色主题"
        case .black: "黑色主题"
        case .system: visibleScheme == .dark ? "暗色主题" : "亮色主题"
        }
    }

    private var drawerAccountHeader: some View {
        let _ = EhBodyCounter.count("DrawerAccountHeader")
        return VStack(alignment: .leading, spacing: 16) {
            Button {
                openDrawerActivity(accountProfile.memberID.map(DrawerActivity.avatar) ?? .signIn)
            } label: {
                // MainActivity.updateProfile: `default_avatar` until a picture is set.
                Group {
                    if accountProfile.avatar == nil {
                        Image("default_avatar").resizable()
                    } else {
                        LocalAccountAvatar(bytes: accountProfile.avatar, size: 64)
                    }
                }
                .frame(width: 64, height: 64)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accountProfile.isSignedIn ? "编辑头像" : "登录")
            .accessibilityValue(accountProfile.avatar == nil ? "默认头像" : "本地头像")
            .accessibilityIdentifier("android-drawer-account-avatar")

            if accountProfile.isSignedIn {
                Button {
                    navigation.openDrawerVisit(.profile)
                    setDrawerPresented(false, by: "account header")
                } label: {
                    // nav_header_main.xml: white, `text_small` (14sp).
                    Text(accountProfile.displayTitle)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("android-drawer-account-name")
            } else {
                // Signed out, MainActivity never sets the name: the empty TextView keeps its
                // one 14sp line under the avatar.
                Text(" ")
                    .font(.system(size: 14))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 32)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        // nav_header_main.xml is 160dp tall including Android's 24dp status bar,
        // which here is the drawer's own top inset above this frame.
        .frame(height: windowMetrics.navigationHeaderHeight(belowTopInset: drawerTopInset), alignment: .bottom)
        .background {
            Button { openDrawerActivity(.backdrop) } label: {
                // Android's header is an ImageView, centerCrop: `sadpanda_low_poly`
                // unless the user picked a picture.
                GeometryReader { geometry in
                    Group {
                        if let image = drawerBackdrop.image {
                            Image(uiImage: image).resizable()
                        } else {
                            Image("SadpandaLowPoly").resizable()
                        }
                    }
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height + drawerTopInset)
                    .clipped()
                    .offset(y: -drawerTopInset)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更换侧栏背景")
            .accessibilityValue(drawerBackdrop.image == nil ? "默认背景" : "本地背景")
            .accessibilityIdentifier("android-drawer-background")
        }
        .task(id: accountProfile.memberID) {
            await accountProfile.refreshName()
        }
    }

    /// What the drawer header opens. Android starts SignInScene from the signed-out avatar;
    /// the avatar and header pictures are this port's own editors. Each is a full-window activity
    /// over the window, the open drawer included (`EhWindowActivity`, like settings).
    private enum DrawerActivity: Hashable {
        case signIn, avatar(String), backdrop
    }

    private func openDrawerActivity(_ activity: DrawerActivity) {
        drawerActivity = activity
    }

    @ViewBuilder
    private func drawerActivityContent(_ activity: DrawerActivity) -> some View {
        switch activity {
        case .signIn: LoginView(allowsDismiss: true)
        case .backdrop: DrawerBackdropEditor(backdrop: drawerBackdrop)
        case .avatar(let member): LocalAccountAvatarScene(memberID: member)
        }
    }

    /// Closes the scenes of a finished flow on top of the stack.
    private func closeScenes(_ group: String) {
        guard active.page?.group == group else { return }
        moveScenes { navigation.closePages(group: group) }
    }

    private func drawerRow(_ tab: Tab, selected: Bool) -> some View {
        Button {
            // The Android drawer leaves the current route and drawer intact on reselect.
            guard active.page != nil || active.navigation.sidebarSelection != tab else { return }
            if tab == .settings {
                isDrawerSettingsPresented = true
            } else if tab.isAndroidDrawerRoot {
                // Replace the shell as well as the route: its NavigationStack
                // and list state may still hold a detail or a submitted search.
                navigation.replaceRoot(with: tab)
            } else if [.favorites, .history, .downloads].contains(tab) {
                navigation.openDrawerVisit(tab)
            } else {
                active.navigation.selectFromSidebar(tab)
            }
            setDrawerPresented(false, by: "row selection")
        } label: {
            // Material NavigationView (nav_drawer_main.xml): 48 high, 14sp medium, icon 22
            // and title 60 from the edge (shot light/10); the checked item is `colorPrimary`
            // on a 12% `colorPrimary` shape inset 8 by 4.
            Label {
                Text(tab.androidDrawerTitle)
            } icon: {
                EhDrawableIcon(tab.androidDrawerIcon)
            }
                .labelStyle(EhDrawerItemLabelStyle(selected: selected))
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(EhColor.primary.opacity(selected ? 0.12 : 0))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("adaptive-tab-sidebar-item-\(tab)")
    }

    #endif

    /// macOS's header for a pushed layer: a drawer visit or a tag's gallery list.
    private func drawerVisitHeader(_ title: String, canGoBack: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if canGoBack {
                    Button(action: popWorkspace) {
                        Image(systemName: "chevron.backward")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                    .accessibilityIdentifier("drawer-visit-back")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("drawer-visit-destination")
                Spacer()
            }
            Divider()
        }
        .background(EhColor.windowBackground)
    }

    /// What the layers' `WorkspaceSceneActions` do. Each handler reads the shell's state when it
    /// is called and acts only for the layer on top.
    private var sceneHandlers: WorkspaceSceneHost.Handlers {
        var handlers = WorkspaceSceneHost.Handlers()
        handlers.goBack = { popWorkspace() }
        handlers.openTag = { workspaceID, route in
            guard active.id == workspaceID, !isReaderPresented else { return }
            push(route)
        }
        handlers.startDownload = { workspaceID, request in
            guard active.id == workspaceID, downloadLabelRequest == nil, !isReaderPresented,
                  !request.galleries.isEmpty else { return }
            Task { @MainActor in
                downloadLabelRequest = await DownloadStartFlow.start(request)
            }
        }
        #if os(iOS)
        handlers.openDrawer = { workspaceID in
            guard active.id == workspaceID, !isReaderPresented else { return }
            setDrawerPresented(true, by: "menu button")
        }
        handlers.open = { workspaceID, page in
            EhDiagnostics.log("open page: top=\(active.id == workspaceID) reader=\(isReaderPresented) "
                              + "layers=\(navigation.layers.count) motions=\(sceneMotions)")
            guard active.id == workspaceID, !isReaderPresented else { return }
            moveScenes { navigation.push(page) }
            EhDiagnostics.log("open page: pushed, layers=\(navigation.layers.count)")
        }
        handlers.closeGroup = { group in closeScenes(group) }
        handlers.requestDirectRead = { workspaceID, gallery in
            guard active.id == workspaceID, !isReaderPresented else { return }
            readerLayer.open(ReaderLaunch(gallery: gallery))
        }
        #endif
        return handlers
    }

    private func popWorkspace() {
        EhDiagnostics.log("back button: target=\(String(describing: navigation.backTarget)) layers=\(navigation.layers.count)")
        guard let target = navigation.backTarget else { return }
        commitBack(target)
    }

    private func commitBack(_ target: WorkspaceNavigationSession.BackTarget) {
        #if os(iOS)
        if case .drawer = target {
            withAnimation(DrawerMotion.animation()) {
                if navigation.commitBack(target) {
                    drawerBackEdge = nil
                    EhDiagnostics.log("left drawer closed by back")
                }
            }
            return
        }
        #endif
        moveScenes { _ = navigation.commitBack(target) }
    }

    private func push(_ route: TagWorkspaceRoute) {
        let departing = active.id
        sceneMotions += 1
        withAnimation(.easeInOut(duration: 0.28), completionCriteria: .removed) {
            navigation.push(route, keepingDepartureVisible: true)
        } completion: {
            navigation.finishTransition(from: departing)
            sceneMotions -= 1
        }
    }

    /// A push or pop slide. Scenes are settled again once every slide, removals included, ends.
    private func moveScenes(_ action: () -> Void) {
        sceneMotions += 1
        withAnimation(.easeInOut(duration: 0.28), completionCriteria: .removed, action) {
            sceneMotions -= 1
        }
    }

    private func transition(_ action: () -> Void) {
        withAnimation(.easeInOut(duration: 0.28), action)
    }
}

/// Moves a scene sideways as Android's scene animations do (a pushed scene slides in from the
/// trailing edge over the one it covers, which moves a quarter of the way out). The move is a
/// visual effect, not an offset in the view tree: SwiftUI resolves a view's safe area from where
/// it sits in the window, offset included, so an offset scene took other insets than the window
/// (a covered list lost the landscape notch's insets and came back narrower after Back), and
/// keeping its insets meant safe-area modifiers around every layer, through which each push and
/// Back measured the scene's whole content again.
private struct EhSceneSlide: ViewModifier {
    let offset: CGFloat

    func body(content: Content) -> some View {
        content.visualEffect { [offset] effect, _ in effect.offset(x: offset) }
    }

    /// A pushed scene's entry from, and its exit to, `distance` beyond the trailing edge. The
    /// effect moves the drawing only: a departing scene still lies over the one it uncovers,
    /// so it takes no touches while it leaves.
    struct Entry: Transition {
        let distance: CGFloat

        func body(content: Content, phase: TransitionPhase) -> some View {
            content.modifier(EhSceneSlide(offset: phase.isIdentity ? 0 : distance))
                .allowsHitTesting(phase != .didDisappear)
        }
    }
}

/// One layer's content. Its inputs are the layer, the window's clipboard inbox and the layer's
/// actions object, all references that stay the same, and it reads no environment value that a
/// navigation step changes, so the shell's passes do not run its body (or its pages') again.
private struct MainTabWorkspace: View {
    @Bindable var workspace: WorkspaceLayer
    let clipboardInbox: WindowClipboardInbox?
    let actions: WorkspaceSceneActions
    @State private var isBatchSelecting = false
    #if os(macOS)
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehMacWorkspaceCommandGate) private var macCommandGate
    @State private var selectedGalleries: [Tab: GalleryInfo] = [:]
    @State private var selectedGalleryOrigins: [Tab: WorkspaceGalleryDestination] = [:]
    @State private var mountedMacTabs: Set<Tab> = []
    #endif

    typealias Tab = MainTab

    private var selectedTab: Tab { workspace.navigation.selection }

    private var tabSelection: Binding<Tab> {
        Binding(get: { workspace.navigation.selection }, set: { workspace.navigation.select($0) })
    }

    #if os(iOS)
    @State private var nestedNavigation = false
    #endif

    private var clipboardDelivery: some View {
        WorkspaceClipboardDelivery(inbox: clipboardInbox, isBatchSelecting: isBatchSelecting) { gallery in
            #if os(macOS)
            selectedGalleryOrigins[selectedTab] = nil
            selectedGalleries[selectedTab] = gallery
            #else
            // A copied gallery link opens as a detail scene, like any other detail.
            actions.open(.gallery(WorkspaceGalleryDestination(gallery: gallery)))
            #endif
        }
    }

    var body: some View {
        #if os(macOS)
        NavigationSplitView {
            List(Tab.sidebarTabs, id: \.self, selection: tabSelection) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
            }
            .navigationTitle("EhViewer")
            .disabled(isBatchSelecting)
            .accessibilityHidden(isBatchSelecting)
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } content: {
            ZStack {
                ForEach(macTabs, id: \.self) { tab in
                    macLayer(tab) {
                        NavigationStack { macOSContentView(for: tab) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 350, ideal: 480)
        } detail: {
            ZStack {
                ForEach(macTabs, id: \.self) { tab in
                    macLayer(tab) {
                        NavigationStack {
                            if let gallery = selectedGalleries[tab] {
                                if let origin = selectedGalleryOrigins[tab], origin.gallery.gid == gallery.gid {
                                    origin.view()
                                } else {
                                    GalleryDetailView(gallery: gallery).id(gallery.gid)
                                }
                            } else {
                                ContentUnavailableView("选择画廊", systemImage: "photo.stack",
                                                       description: Text("从列表选择一个画廊"))
                            }
                        }
                    }
                }
            }
        }
        .onPreferenceChange(EhWorkspaceBatchSelectionKey.self) { isBatchSelecting = $0 }
        .onChange(of: isBatchSelecting) { _, selecting in workspace.canGoBack = !selecting }
        .onChange(of: selectedTab, initial: true) { _, tab in
            mountedMacTabs.insert(tab)
        }
        .focusedSceneValue(\.ehMacTabCommands, macTabCommands)
        .background { clipboardDelivery }
        #else
        // One scene per layer (docs/ios-shell-architecture.md): no tab row,
        // no retained hidden tabs, no shell header. The page draws its header.
        Group {
            VStack(spacing: 0) {
                Group {
                    if let page = workspace.page { page.make() } else { tabContent(selectedTab) }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ehTabBarDriver(active: true)
                    .environment(\.ehHomeReselect, workspace.homeReselect)
                    .environment(\.ehWorkspaceBackRequest, workspace.backRequest)
                    .onPreferenceChange(EhWorkspaceLocalBackKey.self) { workspace.hasLocalBack = $0 }
                    .onPreferenceChange(EhWorkspaceRightDrawerKey.self) { workspace.showsRightDrawer = $0 }
                    .onPreferenceChange(EhWorkspaceBatchSelectionKey.self) { isBatchSelecting = $0 }
            }
        }
        // A page still pushing inside its own NavigationStack (Profile) owns Back until it
        // returns. Scene pages have no inner stack, so their own signal never applies.
        .onPreferenceChange(EhHidesTabBarKey.self) { nestedNavigation = workspace.page == nil && $0 }
        .onChange(of: !nestedNavigation && !isBatchSelecting,
                  initial: true) { _, canGoBack in workspace.canGoBack = canGoBack }
        .background { clipboardDelivery }
        #endif
    }

    #if os(macOS)
    private var macTabCommands: MacTabCommands? {
        guard workspaceIsActive, macCommandGate.allows(), !isBatchSelecting else { return nil }
        return MacTabCommands { tab in
            guard macCommandGate.allows(), !isBatchSelecting else { return }
            workspace.navigation.select(tab)
        }
    }

    private var macTabs: [Tab] {
        Tab.sidebarTabs.filter { $0 == selectedTab || mountedMacTabs.contains($0) }
    }

    private func macLayer<Content: View>(_ tab: Tab, @ViewBuilder content: () -> Content) -> some View {
        let active = selectedTab == tab
        return content()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(!active)
            .environment(\.ehWorkspaceIsActive, workspaceIsActive && active)
            .environment(\.ehMacWorkspaceCommandGate, MacWorkspaceCommandGate(workspaceID: workspace.id, tab: tab) {
                macCommandGate.allows() && selectedTab == tab && !isBatchSelecting
            })
            .transformPreference(EhWorkspaceBatchSelectionKey.self) { if !active { $0 = false } }
    }

    @ViewBuilder
    private func macOSContentView(for tab: Tab) -> some View {
        let selection = Binding<GalleryInfo?>(get: { selectedGalleries[tab] }, set: { selectedGalleries[tab] = $0 })
        let selectOrigin: (WorkspaceGalleryDestination) -> Void = { selectedGalleryOrigins[tab] = $0 }
        if let route = workspace.route, workspace.entryTab == tab {
            GalleryListView(workspace: route, selection: selection, selectedOrigin: selectOrigin)
        } else {
        switch tab {
        case .home:
            GalleryListView(mode: .home, selection: selection, selectedOrigin: selectOrigin)
        case .subscription:
            GalleryListView(mode: .subscription, selection: selection, selectedOrigin: selectOrigin)
        case .popular:
            GalleryListView(mode: .popular, selection: selection, selectedOrigin: selectOrigin)
        case .toplist:
            TopListScene()
        case .favorites:
            FavoritesView(selection: selection, selectedOrigin: selectOrigin)
        case .downloads:
            DownloadsView(persistsPreferences: workspace.route == nil && workspace.downloadNotification == nil,
                          notification: workspace.downloadNotification)
        case .history:
            HistoryView()
        case .settings:
            SettingsView()
        case .profile:
            // macOS 侧边栏平铺全部入口，「我的」的聚合价值不存在；
            // 账号与配额在设置页里已有位置
            ProfileView()
        case .more:
            // macOS 不使用 "更多" 标签，不应出现
            EmptyView()
        }
        }
    }
    #endif

    @ViewBuilder
    private func tabContent(_ tab: Tab) -> some View {
        if let route = workspace.route, workspace.entryTab == tab {
            #if os(iOS)
            BrowseHomeView(route: $workspace.navigation.browse, workspaceRoute: route,
                           onRequestDirectRead: actions.requestDirectRead)
            #else
            BrowseHomeView(route: $workspace.navigation.browse, workspaceRoute: route)
            #endif
        } else {
        switch tab {
        case .home:
            // 浏览容器：顶部横向切页承载首页/订阅/热门/排行
            #if os(iOS)
            BrowseHomeView(route: $workspace.navigation.browse, onRequestDirectRead: actions.requestDirectRead)
            #else
            BrowseHomeView(route: $workspace.navigation.browse)
            #endif
        case .subscription, .popular, .toplist:
            // These sidebar shortcuts are aliases of the retained Home stack on iOS.
            EmptyView()
        case .favorites:
            FavoritesView()
        case .downloads:
            DownloadsView(persistsPreferences: workspace.route == nil && workspace.downloadNotification == nil,
                          notification: workspace.downloadNotification)
        case .history:
            HistoryView()
        case .settings:
            SettingsView()
        case .more:
            // 保留给 iPad/macOS 侧边栏的兼容路径；iPhone 底部栏已改用 .profile
            MoreTabView(onNavigate: { tab in workspace.navigation.select(tab) })
        case .profile:
            ProfileHomeView()
        }
        }
    }
}

/// Opens a gallery link copied in another app in the layer on top. A leaf of its own: whether the
/// shell can take the link now (`ehWorkspaceCanDeliverClipboard`) and whether the layer is
/// active change on every push, pop and drawer, and only this view reads them.
private struct WorkspaceClipboardDelivery: View {
    let inbox: WindowClipboardInbox?
    let isBatchSelecting: Bool
    let open: (GalleryInfo) -> Void
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehWorkspaceCanDeliverClipboard) private var canDeliver

    private var accepted: WindowClipboardInbox.Request? {
        guard workspaceIsActive, canDeliver, !isBatchSelecting else { return nil }
        return inbox?.pending
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: accepted, initial: true) {
                guard let request = accepted, let gallery = inbox?.take(request.id) else { return }
                open(gallery)
            }
    }
}

private struct EhWorkspaceCanDeliverClipboardKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    /// The shell can open a copied gallery link in this layer now: it is on top and no reader,
    /// dialog, drawer or window activity covers it.
    var ehWorkspaceCanDeliverClipboard: Bool {
        get { self[EhWorkspaceCanDeliverClipboardKey.self] }
        set { self[EhWorkspaceCanDeliverClipboardKey.self] = newValue }
    }
}

#if os(iOS)
extension MainTab {
    /// nav_drawer_main.xml's icon for this item.
    var androidDrawerIcon: String {
        switch self {
        case .home: "v_homepage_black_x24"
        case .subscription: "v_eh_subscription_black_x24"
        case .popular: "v_fire_black_x24"
        case .toplist: "v_top_lists_x24"
        case .favorites: "v_heart_black_x24"
        case .history: "v_history_black_x24"
        case .downloads: "v_download_black_x24"
        default: "v_settings_black_x24"
        }
    }

    /// nav_drawer_main.xml's title (values-zh-rCN): the homepage is 主页 there.
    var androidDrawerTitle: String { self == .home ? "主页" : rawValue }
}
#endif

extension MainTab {
    var icon: String {
        switch self {
        case .home: return "house"
        case .subscription: return "bell"
        case .popular: return "flame"
        case .toplist: return "chart.bar"
        case .favorites: return "heart"
        case .downloads: return "arrow.down.circle"
        case .history: return "clock"
        case .settings: return "gear"
        case .more: return "ellipsis.circle"
        case .profile: return "person.crop.circle"
        }
    }

    /// 浮起导航条的图标（选中态用实心变体）
    var filledIcon: String {
        switch self {
        case .home: return "house.fill"
        case .favorites: return "heart.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .history: return "clock.fill"
        case .profile: return "person.crop.circle.fill"
        default: return icon
        }
    }
}

#if os(iOS)
/// The drawer item: icon and title coloured apart, the icon left out of
/// accessibility as a plain Label leaves it.
private struct EhDrawerItemLabelStyle: LabelStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            // Unselected icons take the text colour (itemIconTint).
            configuration.icon
                .foregroundStyle(selected ? EhColor.primary : EhColor.textPrimary)
                .accessibilityHidden(true)
            configuration.title
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? EhColor.primary : EhColor.textPrimary)
        }
        .padding(.leading, 14)
    }
}
#endif

#Preview {
    MainTabView()
}

