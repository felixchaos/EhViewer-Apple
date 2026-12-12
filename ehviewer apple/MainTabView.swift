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
    @State private var downloadSetup: DownloadSetupRequest?
    /// Scene slides in flight (push, pop). See `ehSceneIsSettled`.
    @State private var sceneMotions = 0
    #if os(iOS)
    @State private var directReader: ReaderLaunch?
    @State private var edgeBackTarget: WorkspaceNavigationSession.BackTarget?
    @State private var drawerBackEdge: CGFloat?
    @State private var isDrawerSettingsPresented = false
    @State private var drawerAccountSheet: DrawerAccountSheet?
    @State private var drawerQuota = DrawerImageQuota()
    @AppStorage("show_eh_limits") private var showDrawerQuota = true
    private var accountProfile: AccountProfileStore { .shared }
    private var drawerBackdrop: DrawerBackdrop { .shared }
    #if os(iOS)
    /// The status bar height over the drawer: its header picture reaches up under it.
    @State private var drawerTopInset: CGFloat = 0
    #endif
    #endif
    private var isDirectReaderPresented: Bool {
        #if os(iOS)
        directReader != nil
        #else
        false
        #endif
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: WorkspaceLayer { navigation.active }

    private var canOpenDownloadNotification: Bool {
        #if os(iOS)
        !isDirectReaderPresented && !isDrawerSettingsPresented && drawerAccountSheet == nil && downloadSetup == nil
        #else
        downloadSetup == nil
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

    private func openDownloadNotification() {
        guard let window = notificationWindow.context,
              let destination = notificationInbox.take(for: window, isReady: canOpenDownloadNotification)
        else { return }
        navigation.openDownloadNotification(destination)
        #if os(iOS)
        setDrawerPresented(false)
        #endif
    }

    var body: some View {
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
            #endif
            #if os(iOS)
            .ehLightStatusBar()
            .onChange(of: showDrawerQuota) {
                if !showDrawerQuota { drawerQuota.invalidate() }
                else if navigation.isDrawerPresented { refreshDrawerQuota() }
            }
            .onChange(of: accountProfile.memberID) {
                if drawerAccountSheet?.id != DrawerAccountSheet.backdrop.id { drawerAccountSheet = nil }
                if navigation.isDrawerPresented { refreshDrawerQuota() }
                else { drawerQuota.invalidate() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
                accountProfile.synchronize()
                drawerQuota.invalidate()
                if navigation.isDrawerPresented { refreshDrawerQuota() }
            }
            .sheet(item: $drawerAccountSheet) { sheet in
                switch sheet {
                case .login:
                    LoginView(allowsDismiss: true)
                        .presentationDragIndicator(.visible)
                case .backdrop:
                    DrawerBackdropEditor(backdrop: drawerBackdrop) { drawerAccountSheet = nil }
                        .presentationDetents([.medium, .large])
                case .avatar(let member):
                    NavigationStack {
                        ScrollView {
                            LocalAccountAvatarEditor(memberID: member, startsExpanded: true)
                                .id(member)
                                .padding(20)
                        }
                        .navigationTitle("头像")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { drawerAccountSheet = nil }
                                    .accessibilityIdentifier("drawer-avatar-close")
                            }
                        }
                    }
                    .presentationDetents([.medium, .large])
                }
            }
            .allowsHitTesting(!isDirectReaderPresented && !isDrawerSettingsPresented)
            .accessibilityHidden(isDirectReaderPresented || isDrawerSettingsPresented)
            .overlay {
                if isDrawerSettingsPresented {
                    SettingsView { isDrawerSettingsPresented = false }
                }
            }
            // The reader covers the workspace and its chrome without changing
            // their safe-area layout or the last scroll-driven chrome state.
            .overlay {
                if let directReader {
                    directReader.reader(onRequestClose: { self.directReader = nil })
                }
            }
            #endif
            // Dialogs, popup menus and guides of every scene, the drawer and settings: over the
            // whole window, status bar and home indicator included (EhWindowOverlay).
            .ehWindowOverlayHost()
    }

    private var workspaceSurface: some View {
        GeometryReader { geometry in
            #if os(iOS)
            let compact = !ResponsiveLayout.usesTabSidebar(width: geometry.size.width)
            let drawerOpen = navigation.isDrawerPresented && downloadSetup == nil
            #else
            let compact = false
            #endif
            let distance = compact && !reduceMotion ? geometry.size.width : 0
            ZStack {
                ForEach(navigation.layers) { workspace in
                    let current = workspace.id == active.id
                    #if os(iOS)
                    let openDrawer: () -> Void = {
                        guard active.id == workspace.id, downloadSetup == nil, !isDirectReaderPresented else { return }
                        setDrawerPresented(true)
                    }
                    #endif
                    VStack(spacing: 0) {
                        #if os(macOS)
                        if let route = workspace.route {
                            if current || navigation.outgoingLayer == workspace.id {
                                workspaceHeader(route,
                                                depth: navigation.layers.prefix(while: { $0.id != workspace.id }).filter { $0.route != nil }.count + 1,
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
                            drawerVisitHeader(destination, canGoBack: current && workspace.hasBackAction)
                                .accessibilityHidden(!current)
                        }
                        #endif
                        #if os(iOS)
                        MainTabWorkspace(workspace: workspace,
                                         clipboardInbox: clipboardInbox,
                                         canDeliverClipboard: { canDeliverClipboard(to: workspace) }) { gallery in
                            guard current, active.id == workspace.id, downloadSetup == nil,
                                  directReader == nil else { return }
                            directReader = ReaderLaunch(gallery: gallery)
                        }
                        #else
                        MainTabWorkspace(workspace: workspace,
                                         clipboardInbox: clipboardInbox,
                                         canDeliverClipboard: { canDeliverClipboard(to: workspace) })
                        #endif
                    }
                    .background(EhColor.windowBackground)
                    .offset(x: current ? 0 : -distance * 0.26)
                    .opacity(current || navigation.outgoingLayer == workspace.id ? 1 : 0)
                    .zIndex(Double(navigation.layers.firstIndex { $0.id == workspace.id } ?? 0))
                    .allowsHitTesting(current && downloadSetup == nil && !isDirectReaderPresented)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!current || downloadSetup != nil || isDirectReaderPresented)
                    // SwiftUI orders accessibility by geometry, not zIndex, and hit-tests the
                    // later element first: list the scenes in stack order, as drawn, whatever
                    // size each measures. A departing scene (already off the stack) goes last.
                    .accessibilitySortPriority(-Double(navigation.layers.firstIndex { $0.id == workspace.id }
                                                       ?? navigation.layers.count))
                    // Names the scene's place in the stack. XCTest lists accessibility-hidden
                    // SwiftUI elements, so UI tests find the top scene by this, not by visibility.
                    // A shell-wide surface (download editor, direct reader) covers the top scene too.
                    .accessibilityIdentifier(current && downloadSetup == nil && !isDirectReaderPresented
                                             ? "scene-top" : "scene-covered")
                    .ehSuspendTabBarDriver(!current)
                    .environment(\.ehWorkspaceIsActive, current)
                    #if os(macOS)
                    .environment(\.ehMacWorkspaceCommandGate, MacWorkspaceCommandGate(workspaceID: workspace.id) {
                        active.id == workspace.id && downloadSetup == nil
                    })
                    #endif
                    .environment(\.galleryViewportSize, geometry.size)
                    #if os(iOS)
                    .environment(\.ehSceneIsSettled, sceneMotions == 0)
                    .environment(\.ehSceneChrome, EhSceneChrome(
                        isPushed: navigation.layers.first?.id != workspace.id,
                        canGoBack: current && workspace.hasBackAction,
                        goBack: popWorkspace,
                        openDrawer: openDrawer,
                        scopeTags: workspace.route?.tags ?? []))
                    .environment(\.ehSceneNavigation, EhSceneNavigation { page in
                        guard active.id == workspace.id, downloadSetup == nil, !isDirectReaderPresented else { return }
                        moveScenes { navigation.push(page) }
                    })
                    #endif
                    .environment(\.ehTagWorkspaceNavigation, TagWorkspaceNavigation { route in
                        guard active.id == workspace.id, !isDirectReaderPresented else { return }
                        push(route)
                    })
                    .environment(\.ehDownloadSetupNavigation, DownloadSetupNavigation { request in
                        guard active.id == workspace.id, downloadSetup == nil, !isDirectReaderPresented,
                              !request.galleries.isEmpty else { return }
                        transition { downloadSetup = request }
                    })
                    .transition(distance > 0 ? .offset(x: distance) : .opacity)
                }
            }
            // Scenes slide within the workspace and stop at the status bar.
            // Letting a collapsed list overflow under the bar changed its scroll inset by the bar's
            // height, and covering the list reset that, so rows jumped after a detail or reader.
            .clipped()
            // The whole stack is one container, so the scenes' stack-order priorities stay among
            // themselves. A surface drawn over the stack (the download editor) must come after
            // every scene: SwiftUI lists a lower priority later and XCTest hit-tests the last
            // element it lists. When the scenes and the editor shared one container, a covered
            // scene's priority (-1, -2 …) put it after the editor (0), so a detail under the
            // editor took the editor's taps.
            .accessibilityElement(children: .contain)
            .overlay {
                if let downloadSetup {
                    DownloadSetupView(request: downloadSetup) {
                        transition { self.downloadSetup = nil }
                    }
                    .accessibilitySortPriority(-1)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            #if os(iOS)
            // Android's drawer layout paints `colorPrimaryDark` under the status bar
            // (MainActivity.setStatusBarColor); the scrim and the drawer go over it.
            .overlay(alignment: .top) { EhStatusBarStrip() }
            .onChange(of: active.id) { _, _ in setDrawerPresented(false) }
            .onChange(of: downloadSetup != nil) { _, open in
                if open { setDrawerPresented(false) }
            }
            .transformPreference(EhHidesTabBarKey.self) { $0 = $0 || downloadSetup != nil }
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
                if drawerOpen {
                    navigationDrawer(width: min(280, max(0, geometry.size.width - 56)))
                }
            }
            .background {
                LeadingEdgeBackBridge(
                    enabled: edgeBackAvailable,
                    // The visible drawer and workspace are sibling overlay
                    // branches, but share one edge route and one viewport.
                    requiresOwnedHit: false,
                    visibleLeadingEdge: drawerOpen ? drawerBackEdge : nil,
                    onBegin: { edgeBackTarget = edgeBackAvailable ? navigation.backTarget : nil },
                    onFinish: { commit, _ in
                        let beganWith = edgeBackTarget
                        edgeBackTarget = nil
                        guard commit, edgeBackAvailable, let beganWith else { return }
                        commitBack(beganWith)
                    }
                )
                .allowsHitTesting(false)
            }
            #endif
        }
    }

    #if os(iOS)
    private var edgeBackAvailable: Bool {
        // A reader opened from a scene covers it; Back then belongs to the reader.
        navigation.backTarget != nil && downloadSetup == nil && !isDirectReaderPresented
            && !isDrawerSettingsPresented && drawerAccountSheet == nil && !ReaderPresence.shared.isAnyOpen
    }

    private func navigationDrawer(width: CGFloat) -> some View {
        ZStack {
            // DrawerLayout DEFAULT_SCRIM_COLOR 0x99000000.
            Color.black.opacity(0.6).ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                // Spans the window, so its insets are the status bar the drawer reaches under.
                .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { drawerTopInset = $0 }
            HStack(spacing: 0) {
                adaptiveSidebar(width: width)
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minX }) {
                        drawerBackEdge = $0
                    }
                Button {
                    setDrawerPresented(false)
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Navigation Menu")
                .accessibilityIdentifier("android-navigation-scrim")
                .accessibilityAction(.escape) { popWorkspace() }
            }
            .accessibilityAction(.escape) { popWorkspace() }
        }
    }

    private func setDrawerPresented(_ presented: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            navigation.setDrawerPresented(presented)
            if !presented { drawerBackEdge = nil }
        }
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
        VStack(alignment: .leading, spacing: 16) {
            Button {
                drawerAccountSheet = accountProfile.memberID.map(DrawerAccountSheet.avatar) ?? .login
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
                    setDrawerPresented(false)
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
        .frame(height: 136, alignment: .bottom)
        .background {
            Button { drawerAccountSheet = .backdrop } label: {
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

    private enum DrawerAccountSheet: Identifiable {
        case login, avatar(String), backdrop
        var id: String {
            switch self {
            case .login: "login"
            case .backdrop: "backdrop"
            case .avatar(let member): "avatar-\(member)"
            }
        }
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
            setDrawerPresented(false)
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

    private func drawerVisitHeader(_ destination: Tab, canGoBack: Bool) -> some View {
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
                Text(destination.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("drawer-visit-destination")
                Spacer()
            }
            Divider()
        }
        .background(EhColor.windowBackground)
    }

    private func popWorkspace() {
        guard let target = navigation.backTarget else { return }
        commitBack(target)
    }

    private func commitBack(_ target: WorkspaceNavigationSession.BackTarget) {
        #if os(iOS)
        if case .drawer = target {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                if navigation.commitBack(target) { drawerBackEdge = nil }
            }
            return
        }
        #endif
        moveScenes { _ = navigation.commitBack(target) }
    }

    private func push(_ route: TagWorkspaceRoute) {
        if reduceMotion {
            navigation.push(route)
            return
        }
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
        if reduceMotion {
            action()
            return
        }
        sceneMotions += 1
        withAnimation(.easeInOut(duration: 0.28), completionCriteria: .removed, action) {
            sceneMotions -= 1
        }
    }

    private func transition(_ action: () -> Void) {
        if reduceMotion { action() }
        else { withAnimation(.easeInOut(duration: 0.28), action) }
    }

    private func workspaceHeader(_ route: TagWorkspaceRoute, depth: Int, canGoBack: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if canGoBack {
                    Button(action: popWorkspace) {
                        Image(systemName: "chevron.backward")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回上一工作区")
                    .accessibilityIdentifier("workspace-back")
                } else {
                    // An inactive shell or one displaying an inner detail
                    // must not advertise a second, non-actionable AX Back.
                    Color.clear.frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.title).font(.subheadline.weight(.semibold))
                    Text(route.tags.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier("workspace-tags")
                }
                Spacer(minLength: 8)
                Text("\(depth + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("工作区第 \(depth + 1) 层")
                    .accessibilityIdentifier("workspace-depth")
            }
            .padding(.trailing, 16)
            Divider()
        }
        .background(EhColor.windowBackground)
    }
}

private struct MainTabWorkspace: View {
    @Bindable var workspace: WorkspaceLayer
    let clipboardInbox: WindowClipboardInbox?
    let canDeliverClipboard: () -> Bool
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @State private var isBatchSelecting = false
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif
    #if os(macOS)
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
    let onRequestDirectRead: (GalleryInfo) -> Void
    @State private var nestedNavigation = false
    #endif

    private var acceptedClipboard: WindowClipboardInbox.Request? {
        guard workspaceIsActive, canDeliverClipboard(), !isBatchSelecting else { return nil }
        return clipboardInbox?.pending
    }

    private func openAcceptedClipboard() {
        guard let request = acceptedClipboard, let gallery = clipboardInbox?.take(request.id) else { return }
        #if os(macOS)
        selectedGalleryOrigins[selectedTab] = nil
        selectedGalleries[selectedTab] = gallery
        #else
        // A copied gallery link opens as a detail scene, like any other detail.
        sceneNavigation?.openGallery(WorkspaceGalleryDestination(gallery: gallery, origin: .browse))
        #endif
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
        .onChange(of: acceptedClipboard, initial: true) { openAcceptedClipboard() }
        #else
        // One scene per layer (docs/ios-shell-architecture.md): no tab row,
        // no retained hidden tabs, no shell header. The page draws its header.
        Group {
            VStack(spacing: 0) {
                Group {
                    if let page = workspace.page { page.make() } else { tabContent(selectedTab) }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.ehWorkspaceIsActive, workspaceIsActive)
                    .ehTabBarDriver(active: true)
                    .environment(\.ehHomeReselect, workspace.homeReselect)
                    .environment(\.ehWorkspaceBackRequest, workspace.backRequest)
                    .onPreferenceChange(EhWorkspaceLocalBackKey.self) { workspace.hasLocalBack = $0 }
                    .onPreferenceChange(EhWorkspaceBatchSelectionKey.self) { isBatchSelecting = $0 }
            }
        }
        // A page still pushing inside its own NavigationStack (Profile) owns Back until it
        // returns. Scene pages have no inner stack, so their own signal never applies.
        .onPreferenceChange(EhHidesTabBarKey.self) { nestedNavigation = workspace.page == nil && $0 }
        .onChange(of: !nestedNavigation && !isBatchSelecting,
                  initial: true) { _, canGoBack in workspace.canGoBack = canGoBack }
        .onChange(of: acceptedClipboard, initial: true) { openAcceptedClipboard() }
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
            if tab == .favorites {
                FavoritesView(workspaceRoute: route, selection: selection, selectedOrigin: selectOrigin)
            } else if tab == .history {
                HistoryView(workspaceRoute: route)
            } else if tab == .downloads {
                DownloadsView(workspaceRoute: route)
            } else {
                GalleryListView(workspace: route, selection: selection, selectedOrigin: selectOrigin)
            }
        } else {
        switch tab {
        case .home:
            GalleryListView(mode: .home, selection: selection, selectedOrigin: selectOrigin)
        case .subscription:
            GalleryListView(mode: .subscription, selection: selection, selectedOrigin: selectOrigin)
        case .popular:
            GalleryListView(mode: .popular, selection: selection, selectedOrigin: selectOrigin)
        case .toplist:
            GalleryListView(mode: .toplist(period: 15), selection: selection, selectedOrigin: selectOrigin)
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
            if tab == .favorites {
                FavoritesView(workspaceRoute: route)
            } else if tab == .history {
                HistoryView(workspaceRoute: route)
            } else if tab == .downloads {
                DownloadsView(workspaceRoute: route)
            } else {
                #if os(iOS)
                BrowseHomeView(route: $workspace.navigation.browse, workspaceRoute: route,
                               onRequestDirectRead: onRequestDirectRead)
                #else
                BrowseHomeView(route: $workspace.navigation.browse, workspaceRoute: route)
                #endif
            }
        } else {
        switch tab {
        case .home:
            // 浏览容器：顶部横向切页承载首页/订阅/热门/排行
            #if os(iOS)
            BrowseHomeView(route: $workspace.navigation.browse, onRequestDirectRead: onRequestDirectRead)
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

