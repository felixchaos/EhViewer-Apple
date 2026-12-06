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
    @State private var workspaces = [WorkspaceLayer()]
    @Environment(\.ehAppearance) private var appearance
    @Environment(\.colorScheme) private var visibleScheme
    private let notificationInbox = DownloadNotificationInbox.shared
    @State private var outgoingLayer: UUID?
    @State private var downloadSetup: DownloadSetupRequest?
    #if os(iOS)
    @State private var directReaderGallery: GalleryInfo?
    @State private var isTabletSidebarPresented = false
    @State private var drawerBackEdge: CGFloat?
    @State private var isDrawerSettingsPresented = false
    @State private var drawerAccountSheet: DrawerAccountSheet?
    @State private var drawerQuota = DrawerImageQuota()
    @AppStorage("show_eh_limits") private var showDrawerQuota = true
    private var accountProfile: AccountProfileStore { .shared }
    private var drawerBackdrop: DrawerBackdrop { .shared }
    #endif
    private var isDirectReaderPresented: Bool {
        #if os(iOS)
        directReaderGallery != nil
        #else
        false
        #endif
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: WorkspaceLayer { workspaces.last! }

    private var canOpenDownloadNotification: Bool {
        #if os(iOS)
        !isDirectReaderPresented && !isDrawerSettingsPresented && downloadSetup == nil
        #else
        downloadSetup == nil
        #endif
    }

    private func openDownloadNotification() {
        guard canOpenDownloadNotification, let destination = notificationInbox.take() else { return }
        let visit = WorkspaceLayer(drawerVisit: .downloads, downloadNotification: destination)
        outgoingLayer = nil
        if active.downloadNotification != nil {
            workspaces[workspaces.count - 1] = visit
        } else {
            workspaces.append(visit)
        }
        #if os(iOS)
        setDrawerPresented(false)
        #endif
    }

    var body: some View {
        workspaceSurface
            .onChange(of: notificationInbox.pending, initial: true) { openDownloadNotification() }
            .onChange(of: canOpenDownloadNotification) { openDownloadNotification() }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            .overlay(alignment: .topTrailing) {
                if EhOfflineUIFixture.downloadNotificationTrigger {
                    Button("测试通知") {
                        notificationInbox.receive(category: "DOWNLOADING", userInfo: ["gid": EhOfflineUIFixture.downloadNotificationGID])
                    }
                    .accessibilityIdentifier("offline-download-notification-trigger")
                }
                if EhOfflineUIFixture.drawerAccounts {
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
            .onChange(of: showDrawerQuota) {
                if !showDrawerQuota { drawerQuota.invalidate() }
                else if isTabletSidebarPresented { refreshDrawerQuota() }
            }
            .onChange(of: accountProfile.memberID) {
                if drawerAccountSheet?.id != DrawerAccountSheet.backdrop.id { drawerAccountSheet = nil }
                if isTabletSidebarPresented { refreshDrawerQuota() }
                else { drawerQuota.invalidate() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
                accountProfile.synchronize()
                drawerQuota.invalidate()
                if isTabletSidebarPresented { refreshDrawerQuota() }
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
                    DrawerSettingsView { isDrawerSettingsPresented = false }
                }
            }
            // The reader covers the workspace and its chrome without changing
            // their safe-area layout or the last scroll-driven chrome state.
            .overlay {
                if let gallery = directReaderGallery {
                    ImageReaderView(gid: gallery.gid, token: gallery.token, pages: gallery.pages,
                                    galleryHint: gallery, onRequestClose: { directReaderGallery = nil })
                        .id(gallery.gid)
                }
            }
            #endif
    }

    private var workspaceSurface: some View {
        GeometryReader { geometry in
            #if os(iOS)
            let compact = !ResponsiveLayout.usesTabSidebar(width: geometry.size.width)
            let drawerOpen = isTabletSidebarPresented && downloadSetup == nil
            #else
            let compact = false
            #endif
            let distance = compact && !reduceMotion ? geometry.size.width : 0
            ZStack {
                ForEach(workspaces) { workspace in
                    let current = workspace.id == active.id
                    #if os(iOS)
                    let openDrawer: () -> Void = {
                        guard active.id == workspace.id, downloadSetup == nil, !isDirectReaderPresented else { return }
                        setDrawerPresented(true)
                    }
                    #endif
                    VStack(spacing: 0) {
                        if let route = workspace.route {
                            if current || outgoingLayer == workspace.id {
                                workspaceHeader(route,
                                                depth: workspaces.prefix(while: { $0.id != workspace.id }).filter { $0.route != nil }.count + 1,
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
                        #if os(iOS)
                        MainTabWorkspace(workspace: workspace, isTabletSidebarPresented: $isTabletSidebarPresented) { gallery in
                            guard current, active.id == workspace.id, downloadSetup == nil,
                                  directReaderGallery == nil else { return }
                            directReaderGallery = gallery
                        }
                        #else
                        MainTabWorkspace(workspace: workspace)
                        #endif
                    }
                    .background(appearance.windowBackground)
                    .offset(x: current ? 0 : -distance * 0.26)
                    .opacity(current || outgoingLayer == workspace.id ? 1 : 0)
                    .zIndex(Double(workspaces.firstIndex { $0.id == workspace.id } ?? 0))
                    .allowsHitTesting(current && downloadSetup == nil && !isDirectReaderPresented)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!current || downloadSetup != nil || isDirectReaderPresented)
                    .ehSuspendTabBarDriver(!current)
                    .environment(\.ehWorkspaceIsActive, current)
                    .environment(\.galleryViewportSize, geometry.size)
                    #if os(iOS)
                    .environment(\.ehOpenBrowseDrawer, openDrawer)
                    .environment(\.ehOpenCompactDrawer, compact ? openDrawer : nil)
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
            #if os(iOS)
            // Preserve the status-bar edge and horizontal workspace boundary,
            // while letting the page extend behind floating bottom controls.
            .ehWorkspaceChromeClip(
                topOverflow: geometry.safeAreaInsets.top,
                bottomOverflow: compact ? EhSize.tabBarHeight + EhSize.tabBarBottomInset + geometry.safeAreaInsets.bottom : 0
            )
            #else
            .clipped()
            #endif
            .overlay {
                if let downloadSetup {
                    DownloadSetupView(request: downloadSetup) {
                        transition { self.downloadSetup = nil }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            #if os(iOS)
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
                isEnabled: compact,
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
                    enabled: (drawerOpen || (workspaces.count > 1 && active.hasBackAction))
                        && downloadSetup == nil && !isDirectReaderPresented && !isDrawerSettingsPresented
                        && drawerAccountSheet == nil,
                    // The visible drawer and workspace are sibling overlay
                    // branches, but share one edge route and one viewport.
                    requiresOwnedHit: false,
                    visibleLeadingEdge: drawerOpen ? drawerBackEdge : nil,
                    onFinish: { commit, _ in
                        guard commit else { return }
                        if drawerOpen { setDrawerPresented(false) }
                        else { popWorkspace() }
                    }
                )
                .allowsHitTesting(false)
            }
            #endif
        }
    }

    #if os(iOS)
    private func navigationDrawer(width: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.54).ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
                .accessibilityAction(.escape) { setDrawerPresented(false) }
            }
            .accessibilityAction(.escape) { setDrawerPresented(false) }
        }
    }

    private func setDrawerPresented(_ presented: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            isTabletSidebarPresented = presented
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
                    ForEach(Tab.androidDrawerTabs, id: \.self) { tab in
                        drawerRow(tab, selected: sidebarSelection == tab)
                    }
                }
            }
            .accessibilityIdentifier("adaptive-tab-sidebar")
            if showDrawerQuota && accountProfile.isSignedIn {
                Divider()
                DrawerImageQuotaView(state: drawerQuota) { refreshDrawerQuota(force: true) }
            }
            Divider()
            Button {
                AppSettings.shared.theme = appearance.drawerSuccessor(visibleScheme: visibleScheme).rawValue
            } label: {
                Label(appearance.title, systemImage: "circle.lefthalf.filled")
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("android-navigation-theme")
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(appearance.windowBackground)
        .onAppear { refreshDrawerQuota() }
    }

    private var drawerAccountHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                drawerAccountSheet = accountProfile.memberID.map(DrawerAccountSheet.avatar) ?? .login
            } label: {
                LocalAccountAvatar(bytes: accountProfile.avatar, size: 64)
                    .background(.white.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accountProfile.isSignedIn ? "编辑头像" : "登录")
            .accessibilityValue(accountProfile.avatar == nil ? "默认头像" : "本地头像")
            .accessibilityIdentifier("android-drawer-account-avatar")

            Button {
                if accountProfile.isSignedIn {
                    active.navigation.selectFromSidebar(.profile)
                    setDrawerPresented(false)
                } else {
                    drawerAccountSheet = .login
                }
            } label: {
                Text(accountProfile.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("android-drawer-account-name")
        }
        .padding(.leading, 32)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 160, alignment: .bottom)
        .background {
            Button { drawerAccountSheet = .backdrop } label: {
                GeometryReader { geometry in
                    if let image = drawerBackdrop.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .overlay(.black.opacity(0.48))
                    } else {
                        LinearGradient(colors: [Color.ehFixed(0x42352D), Color.ehFixed(0x26201C)],
                                       startPoint: .topTrailing, endPoint: .bottomLeading)
                    }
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
            guard active.navigation.sidebarSelection != tab else { return }
            if tab == .settings {
                isDrawerSettingsPresented = true
            } else if tab.isAndroidDrawerRoot {
                // Replace the shell as well as the route: its NavigationStack
                // and list state may still hold a detail or a submitted search.
                let root = WorkspaceLayer(rootDestination: tab)
                outgoingLayer = nil
                workspaces = [root]
            } else if [.favorites, .history, .downloads].contains(tab) {
                openDrawerVisit(tab)
            } else {
                active.navigation.selectFromSidebar(tab)
            }
            setDrawerPresented(false)
        } label: {
            Label(tab.rawValue, systemImage: tab.icon)
                .foregroundStyle(selected ? EhColor.accent : Color.primary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(selected ? EhColor.accent.opacity(0.15) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("adaptive-tab-sidebar-item-\(tab)")
    }

    private func openDrawerVisit(_ tab: Tab) {
        outgoingLayer = nil
        // Favorites and Downloads reuse their previous visit; History is
        // only a no-op when it is already the checked row.
        if tab != .history, let index = workspaces.lastIndex(where: { $0.drawerVisit == tab }) {
            // A compact tab change may have selected another tab in this
            // visit since it was pushed. Reveal the destination, not that tab.
            workspaces[index].navigation.selectFromSidebar(tab)
            workspaces.removeSubrange((index + 1)..<workspaces.count)
        } else {
            workspaces.append(WorkspaceLayer(drawerVisit: tab))
        }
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
        .background(appearance.windowBackground)
    }

    private func popWorkspace() {
        guard workspaces.count > 1 else { return }
        #if os(iOS)
        if active.hasLocalBack {
            active.backRequest = UUID()
            return
        }
        #endif
        guard active.canGoBack else { return }
        transition { workspaces.removeLast() }
    }

    private func push(_ route: TagWorkspaceRoute) {
        if reduceMotion {
            workspaces.append(WorkspaceLayer(route: route))
            return
        }
        let departing = active.id
        outgoingLayer = departing
        withAnimation(.easeInOut(duration: 0.28), completionCriteria: .logicallyComplete) {
            workspaces.append(WorkspaceLayer(route: route))
        } completion: {
            if outgoingLayer == departing { outgoingLayer = nil }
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
        .background(appearance.windowBackground)
    }
}

@MainActor @Observable
private final class WorkspaceLayer: Identifiable {
    let id = UUID()
    let route: TagWorkspaceRoute?
    let entryTab: MainTab?
    let drawerVisit: MainTab?
    let downloadNotification: DownloadNotificationDestination?
    var navigation: MainTabNavigation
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

    init(route: TagWorkspaceRoute? = nil, rootDestination: MainTab? = nil, drawerVisit: MainTab? = nil,
         downloadNotification: DownloadNotificationDestination? = nil) {
        self.route = route
        self.drawerVisit = drawerVisit
        self.downloadNotification = downloadNotification
        #if os(macOS)
        var initialNavigation = MainTabNavigation(launchPage: AppSettings.shared.launchPage, usesHomeBrowseContainer: false)
        #else
        var initialNavigation = MainTabNavigation(launchPage: AppSettings.shared.launchPage)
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

private struct MainTabWorkspace: View {
    @Environment(\.ehAppearance) private var appearance
    @Bindable var workspace: WorkspaceLayer
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @State private var isBatchSelecting = false
    /// 剪贴板打开画廊 (iOS sheet 展示)
    @State private var clipboardGallery: GalleryInfo?
    #if os(macOS)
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
    @Binding var isTabletSidebarPresented: Bool
    let onRequestDirectRead: (GalleryInfo) -> Void
    @State private var mountedTabs: Set<Tab> = []
    @State private var nestedNavigation = false
    #endif

    var body: some View {
        let _ = NSLog("[RENDER] MainTabView body")
        #if DEBUG
        let _ = Self._printChanges()  // ★ 诊断: 精确显示哪个属性触发了 body 重新求值
        #endif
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
        .onReceive(NotificationCenter.default.publisher(for: .navigateToHome)) { _ in
            guard workspaceIsActive, !isBatchSelecting else { return }
            workspace.navigation.select(.home)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToPopular)) { _ in
            guard workspaceIsActive, !isBatchSelecting else { return }
            workspace.navigation.select(.popular)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToTopList)) { _ in
            guard workspaceIsActive, !isBatchSelecting else { return }
            workspace.navigation.select(.toplist)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToFavorites)) { _ in
            guard workspaceIsActive, !isBatchSelecting else { return }
            workspace.navigation.select(.favorites)
        }
        // 全局强调色：链接、开关、选中态一次性统一到琥珀，
        // 不必逐个视图替换散落的 .blue / .accentColor
        .tint(EhColor.accent)
        .onReceive(NotificationCenter.default.publisher(for: .openGalleryFromClipboard)) { notification in
            guard workspaceIsActive, !isBatchSelecting, let gallery = MainTabNavigation.clipboardGallery(from: notification) else { return }
            selectedGalleryOrigins[selectedTab] = nil
            selectedGalleries[selectedTab] = gallery
        }
        #else
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // The gallery browser hosts its menu in its search row at
                // every width. Keep the standalone entry on other destinations
                // (including gallery detail) that do not display that row.
                if ResponsiveLayout.usesTabSidebar(width: geometry.size.width),
                   selectedTab != .home || nestedNavigation {
                    tabletSidebarToolbar
                }
                ZStack {
                    ForEach(workspace.navigation.retainedTabs.filter { mountedTabs.contains($0) || $0 == selectedTab }, id: \.self) { tab in
                        tabLayer(tab) { tabContent(tab) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.ehHomeReselect, workspace.homeReselect)
                .environment(\.ehWorkspaceBackRequest, workspace.backRequest)
                .onPreferenceChange(EhWorkspaceLocalBackKey.self) { workspace.hasLocalBack = $0 }
                .onPreferenceChange(EhWorkspaceBatchSelectionKey.self) { isBatchSelecting = $0 }
                .onChange(of: selectedTab, initial: true) { _, tab in mountedTabs.insert(tab) }
            }
            .allowsHitTesting(clipboardGallery == nil)
            .accessibilityHidden(clipboardGallery != nil)
            .ehSuspendTabBarDriver(clipboardGallery != nil)
            .overlay {
                if let gallery = clipboardGallery {
                    NavigationStack {
                        GalleryDetailView(gallery: gallery)
                            .id(gallery.gid)
                            .overlay(alignment: .topTrailing) {
                                Button("关闭") { clipboardGallery = nil }
                                    .padding(12)
                            }
                            .ehWorkspaceGalleryDestination()
                    }
                    .background(appearance.windowBackground)
                }
            }
        }
        // 全局强调色：链接、开关、选中态一次性统一到琥珀，
        // 不必逐个视图替换散落的 .blue / .accentColor
        .tint(EhColor.accent)
        .onPreferenceChange(EhHidesTabBarKey.self) { nestedNavigation = $0 }
        .onChange(of: !nestedNavigation && !isBatchSelecting && clipboardGallery == nil,
                  initial: true) { _, canGoBack in workspace.canGoBack = canGoBack }
        .onReceive(NotificationCenter.default.publisher(for: .openGalleryFromClipboard)) { notification in
            guard workspaceIsActive, !isBatchSelecting,
                  let gallery = MainTabNavigation.clipboardGallery(from: notification) else { return }
            clipboardGallery = gallery
        }
        #endif
    }

    #if os(macOS)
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

    #if os(iOS)
    private var tabletSidebarToolbar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if workspaceIsActive {
                    Button {
                        isTabletSidebarPresented = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBatchSelecting)
                    .foregroundStyle(EhColor.accent)
                    .accessibilityLabel("Open Navigation Menu")
                    .accessibilityIdentifier("adaptive-tab-sidebar-toggle")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
                Spacer(minLength: 0)
            }
            Divider()
        }
        .background(appearance.windowBackground)
    }

    /// 保留全部页面的视图状态：切走的页面只是隐藏而不销毁，
    /// 回来时滚动位置与已加载数据都还在。
    @ViewBuilder
    private func tabLayer<Content: View>(
        _ tab: Tab, @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .accessibilityHidden(selectedTab != tab)
            .environment(\.ehWorkspaceIsActive, workspaceIsActive && selectedTab == tab)
            .ehTabBarDriver(active: selectedTab == tab)
            .transformPreference(EhWorkspaceBatchSelectionKey.self) { selecting in
                if selectedTab != tab { selecting = false }
            }
            .transformPreference(EhWorkspaceLocalBackKey.self) { available in
                if selectedTab != tab { available = false }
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

#Preview {
    MainTabView()
        .environment(AppState())
}
