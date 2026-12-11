//
//  GalleryDetailView.swift
//  ehviewer apple
//
//  画廊详情视图
//

import SwiftUI
import EhModels
import EhDownload
import EhAPI
import EhSettings
import EhDatabase

// MARK: - 标签导航支持 (对齐 Android: onTagClick → 推入新画廊列表到左侧导航栈)

/// 标签搜索导航目标 — 用于 NavigationStack 的 path
struct TagSearchDestination: Hashable {
    let tag: String
}

extension View {
    /// Register once at the root of a stack that pushes tag results in place.
    /// Split layouts with a dedicated sidebar callback keep their own destination.
    func ehPushedTagSearchDestination() -> some View {
        navigationDestination(for: TagSearchDestination.self) { destination in
            GalleryListView(mode: .tag(keyword: destination.tag), isPushed: true)
        }
    }
}

/// 标签导航动作 — 从 Detail 列传递到 Content/Sidebar 列的 NavigationStack
struct TagNavigationAction {
    let navigate: (String) -> Void
}

private struct TagNavigationActionKey: EnvironmentKey {
    static let defaultValue: TagNavigationAction? = nil
}

extension EnvironmentValues {
    var tagNavigationAction: TagNavigationAction? {
        get { self[TagNavigationActionKey.self] }
        set { self[TagNavigationActionKey.self] = newValue }
    }
}

struct TagWorkspaceNavigation {
    let open: (TagWorkspaceRoute) -> Void
}

private struct TagWorkspaceNavigationKey: EnvironmentKey {
    static let defaultValue: TagWorkspaceNavigation? = nil
}

private struct WorkspaceIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var ehTagWorkspaceNavigation: TagWorkspaceNavigation? {
        get { self[TagWorkspaceNavigationKey.self] }
        set { self[TagWorkspaceNavigationKey.self] = newValue }
    }

    var ehWorkspaceIsActive: Bool {
        get { self[WorkspaceIsActiveKey.self] }
        set { self[WorkspaceIsActiveKey.self] = newValue }
    }
}

/// Carries provenance from a row into its detail without making it depend on
/// a different tab's current selection or on a globally published query.
struct WorkspaceGalleryDestination: Hashable {
    let gallery: GalleryInfo
    let origin: TagWorkspaceOrigin
    var route: TagWorkspaceRoute? = nil
    var extra: String = ""
    var filters = GalleryListRequest.Filters()

    @MainActor func view() -> some View {
        GalleryDetailView(gallery: gallery, tagOrigin: origin, tagRoute: route,
                          tagExtra: extra, tagFilters: filters)
            .id(gallery.gid)
    }
}

extension View {
    func ehWorkspaceGalleryDestination() -> some View {
        navigationDestination(for: WorkspaceGalleryDestination.self) { $0.view() }
    }
}


/// The detail's related-search rules are independent of the displayed title
/// language and of the currently open browsing workspace.
nonisolated enum GallerySimilarity {
    case title(String)
    case artist(String)
    case uploader(String)

    // Keep metadata removal separate from the first title separator. Match
    // the reference's ASCII whitespace and chapter-range rules, not a trim
    // of the resulting first component.
    private static let annotations = #"(?:\([^)]*\)|\[[^\]]*\]|\{[^}]*\}|~[^~]*~|[ \t\n\r\x0C\x0B]++)"#
    private static let prefix = try! NSRegularExpression(pattern: "^" + annotations + "*")
    private static let suffix = try! NSRegularExpression(
        pattern: #"(?:[ \t\n\r\x0C\x0B]+[cC][hH].[0-9 \t\n\r\x0C\x0B-]+)?"# + annotations + "*$"
    )

    static func resolve(_ detail: GalleryDetail) -> Self? {
        if let raw = detail.info.title {
            let leadingStripped = strip(prefix, from: raw)
            let clean = strip(suffix, from: leadingStripped)
            let first = clean.prefix { $0 != "|" }
            if !first.isEmpty { return .title(String(first)) }
        }
        if let artist = detail.tags.first(where: { $0.groupName == "artist" && !$0.tags.isEmpty })?.tags.first,
           !ListUrlBuilder.sanitizeKeyword(artist).isEmpty {
            return .artist(artist)
        }
        if let uploader = detail.info.uploader, !ListUrlBuilder.sanitizeKeyword(uploader).isEmpty {
            return .uploader(uploader)
        }
        return nil
    }

    private static func strip(_ regex: NSRegularExpression, from title: String) -> String {
        guard let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range, in: title) else { return title }
        return title.replacingCharacters(in: range, with: "")
    }
}

struct GalleryDetailView: View {
    let gallery: GalleryInfo
    var tagOrigin: TagWorkspaceOrigin = .browse
    var tagRoute: TagWorkspaceRoute? = nil
    var tagExtra: String = ""
    var tagFilters = GalleryListRequest.Filters()

    @Environment(\.ehTagWorkspaceNavigation) private var workspaceNavigation
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(AppSettings.detailCoverSizeKey) private var detailCoverSize = 0
    @State private var vm = GalleryDetailViewModel()
    @State private var downloadStatus = GalleryDetailDownloadStatus()

    private var downloadAction: GalleryDetailDownloadAction? { downloadStatus.action(for: gallery.gid) }
    private var downloadObservation: GalleryDetailDownloadStatus.ObservationKey {
        .init(gid: gallery.gid, active: workspaceIsActive && scenePhase == .active)
    }
    @State private var navigation = GalleryDetailNavigation()
    @State private var readerLaunch: ReaderLaunch?
    private struct DisplayedCover {
        let source: URL
        let context: CloudFavoriteContext
        let fixCoverLink: Bool
        let receipt: ThumbnailReceipt
    }

    @State private var displayedCover: DisplayedCover?
    @State private var coverPreview: CoverPreview?
    @State private var showAllTags = false
    @State private var ratingRoute: GalleryRatingRoute?
    @State private var showFavoritePicker = false
    @State private var resourceRoute: GalleryResourceRoute?
    @State private var downloadNetworkConfirmation: DownloadNetworkPrompt?
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    @State private var removalPrompt: DownloadRemovalPrompt?
    #if os(macOS)
    @Environment(\.ehMacWorkspaceCommandGate) private var macCommandGate
    @State private var macDetailVisible = false

    private var canUseMacGalleryCommands: Bool {
        guard macDetailVisible, workspaceIsActive, macCommandGate.allows() else { return false }
        guard readerLaunch == nil, navigation.isIdle, ratingRoute == nil, !showFavoritePicker else {
            return false
        }
        return coverPreview == nil && resourceRoute == nil && downloadNetworkConfirmation == nil && removalPrompt == nil
    }

    private func macRequestDownload() {
        guard canUseMacGalleryCommands else { return }
        requestDownload()
    }

    private func macToggleFavorite() {
        guard canUseMacGalleryCommands else { return }
        toggleFavorite()
    }

    private var macGalleryCommands: MacGalleryCommands? {
        guard canUseMacGalleryCommands else { return nil }
        let canDownload = downloadAction.map { [.enqueue, .resume, .retry].contains($0) } ?? false
        let download: (() -> Void)? = canDownload ? { macRequestDownload() } : nil
        let favorite: (() -> Void)? = vm.isRefreshing ? nil : { macToggleFavorite() }
        return MacGalleryCommands(download: download, favorite: favorite)
    }
    #endif

    private struct DownloadRemovalPrompt {
        let gid: Int64
        let identity: UUID
        let root: URL
    }

    /// 标签点击导航动作 — 在 Split/三栏布局中将标签列表推入左侧栏
    @Environment(\.tagNavigationAction) private var tagNavigationAction
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.ehSceneChrome) private var sceneChrome
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// As a scene page detail has no navigation bar at any width: its back, drawer and
    /// menu buttons float over the cover, like Android's detail scene.
    private var usesCompactDetailToolbar: Bool {
        if sceneNavigation != nil { return true }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.usesRegularDetailToolbar { return false }
        #endif
        return horizontalSizeClass == .compact
    }

    private func goBack() {
        if let sceneChrome { sceneChrome.goBack() } else { dismiss() }
    }

    /// Detail's pages are scenes of their own (Android GalleryInfoScene, GalleryCommentsScene,
    /// GalleryPreviewsScene). The detail model still decides when a child may open.
    private func openChildScene(_ child: GalleryDetailNavigation.Destination?) {
        guard let child, let sceneNavigation else { return }
        navigation.childPopped()
        if case .version(let target) = child {
            sceneNavigation.openGallery(target)
        } else {
            sceneNavigation.open(EhScenePage { AnyView(detailChild(child)) })
        }
    }
    #endif

    private struct CoverPreview: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var childDestination: Binding<GalleryDetailNavigation.Destination?> {
        Binding(get: { navigation.child }, set: { if $0 == nil { navigation.childPopped() } })
    }

    private var versionPresentation: Binding<GalleryDetailNavigation.VersionPicker?> {
        Binding(get: { navigation.versionPicker }, set: { if $0 == nil { navigation.dismissPicker() } })
    }

    private var detailScope: GalleryDetailScope {
        GalleryDetailScope(gid: gallery.gid, token: gallery.token,
                           session: GalleryActionService.shared.cloudFavoriteContext)
    }

    private func openDetailChild(_ destination: GalleryDetailNavigation.Destination) {
        guard workspaceIsActive else { return }
        navigation.push(destination)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                headerSection
                    // The floating Back target is 44 pt tall; keep it above the cover.
                    .padding(.top, backButtonClearance)
                if let versions = vm.detail?.newVersions, !versions.isEmpty {
                    Button {
                        if workspaceIsActive { navigation.showVersions(versions) }
                    } label: {
                        // ButtonNewVersion: `textColorThemePrimary2`.
                        Label("新版本", systemImage: "doc.on.doc")
                            .font(EhFont.body)
                            .foregroundStyle(EhColor.info)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("gallery-detail-new-versions")
                }
                Divider()
                actionBar
                    .padding(.vertical, 10)
                Divider()
                if let detail = vm.detail {
                    resourceActions(detail)
                    Divider()
                    detailMetadataSummary(detail)
                    Divider()
                    HStack(spacing: 0) {
                        similarityAction(GallerySimilarity.resolve(detail))
                        if detail.info.gid > 0, detailCoverURL != nil {
                            Button {
                                guard let currentCover = currentDisplayedCover else { return }
                                openDetailChild(.coverSearch(.init(
                                    receipt: currentCover.receipt, site: GallerySiteSession.effectiveSite,
                                    context: currentCover.context)))
                            } label: {
                                Label("封面搜索", systemImage: "photo.badge.magnifyingglass")
                                    .font(EhFont.body)
                                    .frame(minHeight: 44)
                                    .padding(.horizontal, 8)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(EhColor.textThemeAccent)
                            .disabled(currentDisplayedCover == nil)
                            .accessibilityIdentifier("gallery-detail-cover-search")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                }

                if vm.isLoading && vm.detail == nil {
                    ProgressView("加载详情...")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if let error = vm.errorMessage {
                    errorSection(error)
                } else {
                    if !vm.tags.isEmpty {
                        tagSection
                        Divider()
                    }
                    // 评论在预览图之前（对齐 Android 布局）
                    // 对齐 Android GalleryDetailScene: Settings.getShowGalleryComment() 控制显示
                    if AppSettings.shared.showGalleryComment {
                        commentSection
                    }
                    if let previewSet = vm.previewSet, !previewSet.isEmpty {
                        previewSection(previewSet)
                    }
                }
            }
        }
        .onChange(of: detailCoverURL) { _, url in
            if displayedCover?.source != url { displayedCover = nil }
        }
        .onChange(of: AppSettings.shared.fixThumbUrl) { _, fix in
            if displayedCover?.fixCoverLink != fix { displayedCover = nil }
        }
        #if os(iOS)
        .fullScreenCover(item: $coverPreview) { cover in
            DetailCoverPreview(url: cover.url) { coverPreview = nil }
                .statusBarHidden(true)
        }
        #else
        .sheet(item: $coverPreview) { cover in
            DetailCoverPreview(url: cover.url) { coverPreview = nil }
                .frame(minWidth: 520, minHeight: 520)
        }
        #endif
        #if os(iOS)
        .fullScreenCover(item: versionPresentation, onDismiss: finishVersionPresentation) { picker in
            versionPicker(picker).presentationBackground(.clear)
        }
        #else
        .sheet(item: versionPresentation, onDismiss: finishVersionPresentation) { picker in
            versionPicker(picker)
        }
        #endif
        .ehStackDestination(item: childDestination) { detailChild($0) }
        #if os(iOS)
        .onChange(of: navigation.child) { _, child in openChildScene(child) }
        #endif
        #if os(iOS)
        // 详情是沉浸式页面：底部浮条会盖住预览网格，且这一屏没有平级切换的需要
        .ehHidesTabBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(usesCompactDetailToolbar ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !usesCompactDetailToolbar {
                ToolbarItem(placement: .topBarTrailing) { detailMenu(floating: false) }
            }
        }
        .overlay(alignment: .topLeading) {
            // iPhone: 自定义返回按钮 (导航栏隐藏后)
            if usesCompactDetailToolbar {
                HStack(spacing: 4) {
                    AppBackButton(action: goBack, style: .dark)
                        .accessibilityIdentifier("gallery-detail-back")
                    // Android opens the drawer from every scene, detail included.
                    if let sceneChrome {
                        AppBackButton(action: sceneChrome.openDrawer, style: .dark,
                                      symbol: "line.3.horizontal", label: "打开导航菜单")
                            .accessibilityIdentifier("scene-drawer")
                    }
                }
                .padding(.top, 4)
                .padding(.leading, 12)
            }
        }
        .overlay(alignment: .topTrailing) {
            if usesCompactDetailToolbar {
                detailMenu(floating: true)
                    .padding(.top, 4)
                    .padding(.trailing, 12)
            }
        }
        .enableEdgeSwipeBack(usesCompactDetailToolbar && sceneNavigation == nil)
        #else
        .toolbar {
            ToolbarItem(placement: .primaryAction) { detailMenu(floating: false) }
        }
        #endif
        #if os(iOS)
        .ehReaderModal($readerLaunch) {
            vm.checkReadingProgress(gid: gallery.gid)
        }
        #else
        .navigationDestination(isPresented: Binding(
            get: { readerLaunch != nil },
            set: { if !$0 { readerLaunch = nil; vm.checkReadingProgress(gid: gallery.gid) } }
        )) {
            if let readerLaunch { readerLaunch.reader() }
        }
        #endif
        .task(id: detailScope) { [scope = detailScope] in
            // Native Back can remount the surface, but only a new gallery or
            // committed session should replace a loaded snapshot.
            await vm.activate(scope)
        }
        .task(id: downloadObservation) { [key = downloadObservation] in
            await downloadStatus.observe(key)
        }
        #if os(macOS)
        .focusedSceneValue(\.ehMacGalleryCommands, macGalleryCommands)
        .onAppear { macDetailVisible = true }
        .onDisappear { macDetailVisible = false }
        #endif
        #if os(iOS)
        .fullScreenCover(item: $ratingRoute) { route in
            ratingDialog(route).presentationBackground(.clear)
        }
        #else
        .sheet(item: $ratingRoute) { route in ratingDialog(route) }
        #endif
        .onChange(of: detailScope) { _, scope in
            if ratingRoute?.scope != scope { ratingRoute = nil }
        }
        .downloadNetworkPrompt($downloadNetworkConfirmation)
        .alert("移除离线文件？", isPresented: Binding(
            get: { removalPrompt != nil },
            set: { if !$0 { removalPrompt = nil } }
        ), presenting: removalPrompt) { prompt in
            Button("取消", role: .cancel) {}
            Button("移除下载文件", role: .destructive) {
                Task {
                    let outcome = await AppDownloadRuntime.manager.deleteFinishedDownloads(
                        matching: [prompt.gid: prompt.identity], in: prompt.root
                    )
                    outcome.reportFailure()
                }
            }
        } message: { _ in
            Text("仅删除离线下载。收藏和阅读进度不变。")
        }
        .sheet(item: $resourceRoute) { route in
            switch route {
            case .torrent(let gid, let token, let url):
                TorrentListView(gid: gid, token: token, torrentUrl: url)
            case .archive(let gid, let token, let url, let purpose):
                ArchiveDownloadView(gid: gid, token: token, archiveUrl: url, purpose: purpose)
            }
        }
    }

    /// One command set shared by the compact overlay and native wide toolbar.
    private func detailMenu(floating: Bool) -> some View {
        let url = canonicalGalleryURL(for: gallery)
        return Menu {
            Button {
                Task { await vm.loadDetail(gid: gallery.gid, token: gallery.token, forceReload: true) }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(!vm.canRefreshDetail || url == nil)
            .accessibilityIdentifier("gallery-detail-refresh")

            if let url {
                Button {
                    #if os(iOS)
                    UIApplication.shared.open(url)
                    #else
                    NSWorkspace.shared.open(url)
                    #endif
                } label: {
                    Label("在浏览器中打开", systemImage: "safari")
                }
                .accessibilityIdentifier("gallery-detail-browser")

                Button {
                    GalleryActionService.shared.copyLink(gid: gallery.gid, token: gallery.token)
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }
            }
        } label: {
            Group {
                if vm.isLoading && vm.detail != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .frame(width: 44, height: 44)
            .foregroundStyle(floating ? EhColor.onToolbar : EhColor.textPrimary)
            .background(floating ? .black.opacity(0.5) : .clear, in: Circle())
            .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
        .accessibilityIdentifier(floating ? "gallery-detail-menu-compact" : "gallery-detail-menu-regular")
    }

    // MARK: - Header

    private var detailCoverURL: URL? {
        [vm.detail?.info.thumb, gallery.thumb].lazy.compactMap { value -> URL? in
            guard let value, let url = URL(string: value),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty else { return nil }
            return url
        }.first
    }

    private var currentDisplayedCover: DisplayedCover? {
        guard let cover = displayedCover, cover.source == detailCoverURL,
              cover.context == GalleryActionService.shared.cloudFavoriteContext,
              cover.fixCoverLink == AppSettings.shared.fixThumbUrl else { return nil }
        return cover
    }

    private var headerGallery: GalleryInfo {
        guard var info = vm.detail?.info else { return gallery }
        if info.title?.isEmpty != false { info.title = gallery.title }
        if info.titleJpn?.isEmpty != false { info.titleJpn = gallery.titleJpn }
        if info.pages <= 0 { info.pages = gallery.pages }
        return info
    }

    private var headerSection: some View {
        let info = headerGallery
        return HStack(alignment: .top, spacing: 14) {
            if let url = detailCoverURL {
                Button {
                    coverPreview = CoverPreview(url: url)
                } label: {
                    let context = GalleryActionService.shared.cloudFavoriteContext
                    let fixCoverLink = AppSettings.shared.fixThumbUrl
                    EhCoverThumbnail(url: url.absoluteString, size: coverSize, cornerRadius: 8) { receipt in
                        guard context == GalleryActionService.shared.cloudFavoriteContext,
                              fixCoverLink == AppSettings.shared.fixThumbUrl,
                              url == detailCoverURL else { return }
                        displayedCover = DisplayedCover(source: url, context: context,
                                                       fixCoverLink: fixCoverLink, receipt: receipt)
                        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                        EhOfflineUIFixture.seedPreferredCoverAfterFallbackDisplay(receipt)
                        #endif
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看封面")
                .accessibilityIdentifier("gallery-detail-open-cover")
            } else {
                EhCoverThumbnail(url: nil, size: coverSize, cornerRadius: 8)
            }

            VStack(alignment: .leading, spacing: 5) {
                let title = Text(info.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle))
                    .font(EhFont.title)
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                if let regularTitle = vm.detail?.info.title, !regularTitle.isEmpty {
                    Button {
                        #if os(iOS)
                        UIPasteboard.general.string = regularTitle
                        #else
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(regularTitle, forType: .string)
                        #endif
                        EhToast.success("已复制标题")
                    } label: {
                        title.multilineTextAlignment(.leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("复制原始标题")
                    .accessibilityIdentifier("gallery-detail-copy-title")
                } else {
                    title
                }

                if let uploader = vm.detail?.info.uploader ?? gallery.uploader,
                   !ListUrlBuilder.sanitizeKeyword(uploader).isEmpty {
                    HStack(spacing: 4) {
                        Button {
                            openDetailChild(.related(
                                .init(query: uploader,
                                      applying: .init(mode: .uploader, cacheMode: SearchMode.uploader.rawValue)),
                                title: uploader
                            ))
                        } label: {
                            Text(uploader)
                                .foregroundStyle(EhColor.textThemePrimary)
                                .lineLimit(1)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gallery-detail-uploader")

                        if let posted = vm.detail?.info.posted ?? gallery.posted {
                            Text("· " + posted)
                                .foregroundStyle(EhColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .font(EhFont.meta)
                }

                Spacer(minLength: 4)

                // 评分放大成主要信息：这是详情页最常被扫的一个数字
                Button {
                    guard vm.hasCurrentDetail(detailScope) else { return }
                    if let route = vm.makeRatingRoute(for: detailScope) {
                        ratingRoute = route
                    } else if !vm.hasGalleryCredentials {
                        EhToast.info("请先登录")
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(String(format: "%.2f", vm.detail?.info.rating ?? gallery.rating))
                            .font(EhFont.rating)
                            .foregroundStyle(EhColor.textPrimary)
                        Text(ratingSuffix)
                            .font(EhFont.meta)
                            .foregroundStyle(EhColor.textTertiary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!vm.hasCurrentDetail(detailScope) || vm.ratingPending || vm.isRefreshing)
                .accessibilityIdentifier("gallery-detail-rate")

                HStack(spacing: EhSpacing.row) {
                    let category = vm.detail?.info.category ?? gallery.category
                    if category.rawValue > 0, category.rawValue.nonzeroBitCount == 1,
                       EhCategory.all.contains(category) {
                        Button {
                            openDetailChild(.related(
                                .init(query: "", applying: .init(category: category.rawValue)),
                                title: category.displayName
                            ))
                        } label: {
                            Text(category.displayName)
                                .foregroundStyle(category.labelColor)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gallery-detail-category")
                    }
                    if vm.detail == nil, info.pages > 0 { Text("\(info.pages) 页") }
                }
                .font(EhFont.mono(12))
                .foregroundStyle(EhColor.textSecondary)
            }
        }
        .padding(EhSpacing.page)
    }

    private func versionPicker(_ picker: GalleryDetailNavigation.VersionPicker) -> some View {
        GalleryVersionPicker(versions: picker.versions, onSelect: { version in
            navigation.chooseVersion(id: picker.id, destination: galleryDestination(
                GalleryInfo(gid: version.gid, token: version.token, title: version.name,
                            posted: version.posted.isEmpty ? nil : version.posted)
            ))
        }, onCancel: {
            navigation.dismissPicker(id: picker.id)
        })
    }

    private func finishVersionPresentation() {
        navigation.pickerDidDismiss(workspaceIsActive: workspaceIsActive)
    }

    private func galleryDestination(_ target: GalleryInfo) -> WorkspaceGalleryDestination {
        WorkspaceGalleryDestination(gallery: target, origin: tagOrigin,
                                    route: tagRoute, extra: tagExtra, filters: tagFilters)
    }

    @ViewBuilder
    private func detailChild(_ destination: GalleryDetailNavigation.Destination) -> some View {
        switch destination {
        case .metadata:
            if let detail = vm.detail {
                GalleryMetadataView(
                    metadata: GalleryMetadata(detail,
                        link: detail.info.gid > 0 && !detail.info.token.isEmpty
                            ? GalleryActionService.shared.galleryURL(gid: detail.info.gid, token: detail.info.token)
                            : nil),
                    parentDestination: { galleryDestination($0) }
                )
            }
        case .coverSearch(let route):
            GalleryCoverSearchPage(route: route) { galleryDestination($0) }
        case .related(let search, let title):
            GalleryListView(detailSearch: search, title: title)
                #if os(iOS)
                .toolbar(.visible, for: .navigationBar)
                #endif
        case .version(let target):
            AnyView(target.view())
        case .previews:
            if let previewSet = vm.previewSet, vm.hasCurrentDetail(detailScope) {
                GalleryPreviewsView(scope: detailScope, totalPages: vm.previewPages,
                                    galleryPages: vm.detail?.info.pages ?? gallery.pages,
                                    initialPreviewSet: previewSet)
            }
        case .comments:
            GalleryCommentsView(
                gid: gallery.gid, token: gallery.token,
                apiUid: vm.detail?.apiUid ?? -1, apiKey: vm.detail?.apiKey ?? "",
                initialComments: vm.comments, hasMore: vm.hasMoreComments,
                onChanged: { list, session in
                    vm.updateComments(list, scope: GalleryDetailScope(
                        gid: gallery.gid, token: gallery.token, session: session))
                }
            )
        }
    }

    private func detailMetadataSummary(_ detail: GalleryDetail) -> some View {
        Button {
            openDetailChild(.metadata)
        } label: {
            VStack(spacing: 8) {
                HStack {
                    Text(verbatim: detail.language ?? "")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if detail.info.pages > 0 { Text("\(detail.info.pages) 页") }
                    Text(verbatim: detail.size ?? "")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                HStack {
                    Text("收藏 \(detail.favoriteCount) 次")
                    Spacer()
                    Text(verbatim: detail.info.posted ?? "")
                }
                // Section links are `textColorThemeAccent`.
                Text("查看更多信息")
                    .foregroundStyle(EhColor.textThemeAccent)
                    .padding(.top, 4)
            }
            .font(EhFont.body)
            .foregroundStyle(EhColor.textPrimary)
            .padding(EhSpacing.page)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看更多信息")
        .accessibilityIdentifier("gallery-detail-more-information")
    }

    private func ratingDialog(_ route: GalleryRatingRoute) -> some View {
        GalleryRatingDialog(average: route.average,
            onCancel: { ratingRoute = nil },
            onConfirm: { rating in
                guard ratingRoute?.id == route.id else { return }
                ratingRoute = nil
                Task { await vm.rateGallery(route, rating: rating) }
            }
        )
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        .overlay(alignment: .top) {
            if EhOfflineUIFixture.ratingSessionFixture {
                Button("切换测试会话") {
                    EhOfflineUIFixture.rotateRatingSession(gid: route.scope.gid, token: route.scope.token)
                }
                .accessibilityIdentifier("gallery-rating-fixture-switch-session")
                .padding(.top, 32)
            }
        }
        #endif
    }

    private var ratingSuffix: String {
        if let count = vm.detail?.ratingCount, count > 0 {
            return "/ 5 · \(count) 评分"
        }
        return "/ 5"
    }

    /// 详情页封面尺寸 (对齐 Android Settings.KEY_DETAIL_SIZE)
    /// 浮起返回按钮占掉的高度。iPhone 才有（iPad/Mac 用系统导航栏）。
    private var backButtonClearance: CGFloat {
        #if os(iOS)
        // Include the overlay's 4 pt top inset and 4 pt of separation.
        usesCompactDetailToolbar ? AppBackButton.hitTargetSize + 8 : 0
        #else
        0
        #endif
    }

    private var coverSize: CGSize {
        detailCoverSize == 1
            ? CGSize(width: 160, height: 224)
            : CGSize(width: 120, height: 168)
    }

    private func resourceActions(_ detail: GalleryDetail) -> some View {
        GalleryResourceActions(
            shareURL: shareURL(for: detail.info),
            torrentCount: detail.torrentCount,
            showTorrents: {
                guard resourceRoute == nil else { return }
                resourceRoute = .torrent(gid: gallery.gid, token: gallery.token,
                    url: detail.torrentUrl.flatMap { $0.isEmpty ? nil : $0 })
            },
            showArchive: { purpose in
                guard resourceRoute == nil else { return }
                guard vm.hasGalleryCredentials else { EhToast.info("请先登录"); return }
                guard let url = detail.archiveUrl, !url.isEmpty else {
                    EhToast.info("无可用归档")
                    return
                }
                resourceRoute = .archive(gid: gallery.gid, token: gallery.token, url: url, purpose: purpose)
            }
        )
    }

    private func shareURL(for info: GalleryInfo) -> URL? {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.galleryResourceFixture {
            return URL(string: "https://fixture.invalid/g/\(info.gid)/\(info.token)/")
        }
        #endif
        return canonicalGalleryURL(for: info)
    }

    private func canonicalGalleryURL(for info: GalleryInfo) -> URL? {
        let url = GalleryActionService.shared.galleryURL(gid: info.gid, token: info.token)
        guard case .detail? = GallerySearchLink(url) else { return nil }
        return URL(string: url)
    }

    // MARK: - Action Bar

    private var readButtonTitle: String {
        // 有进度就是「继续阅读」，不必把页码也塞进按钮——
        // 页码在列表行的「读至 N」上已经有了，按钮上再写一遍只是把文案变长。
        vm.hasReadingProgress ? "继续阅读" : "阅读"
    }

    private func openReader(at position: ReaderLaunch.Position = .resume) {
        guard workspaceIsActive, navigation.isIdle, readerLaunch == nil else { return }
        readerLaunch = ReaderLaunch(gid: gallery.gid, token: gallery.token,
                                    pages: vm.detail?.info.pages ?? gallery.pages,
                                    previewSet: vm.detail?.previewSet, position: position)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                // 对齐 Android: 阅读按钮不传 KEY_PAGE，让阅读器自行恢复进度
                openReader()
            } label: {
                Label(readButtonTitle, systemImage: "book")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(EhFilledButtonStyle(height: EhSize.actionButtonHeight))
            .accessibilityIdentifier("gallery-detail-read")
            .layoutPriority(1)

            EhSquareIconButton(
                symbol: isFavorited ? "heart.fill" : "heart",
                tint: isFavorited ? EhColor.danger : EhColor.textPrimary
            ) {
                toggleFavorite()
            }
            .disabled(vm.isRefreshing || vm.favoriteMutationInFlight)
            .accessibilityIdentifier("gallery-detail-favorite")
            .accessibilityAddTraits(isFavorited ? .isSelected : [])
            // 对齐 Android: 长按收藏始终弹出收藏夹选择，即使已设默认
            .onLongPressGesture { showFavoritePicker = true }

            detailDownloadControl

        }
        .padding(.horizontal, EhSpacing.page)
        .padding(.vertical, 8)
        .sheet(isPresented: $showFavoritePicker) {
            FavoriteSlotPicker(
                onSelect: { slot in
                    showFavoritePicker = false
                    if slot == -1 {
                        // 本地收藏 (对齐 Android FAV_CAT_LOCAL)
                        vm.addLocalFavorite(gallery: gallery)
                    } else {
                        Task { await vm.addFavorite(gid: gallery.gid, token: gallery.token, slot: slot) }
                    }
                },
                onCancel: { showFavoritePicker = false }
            )
            .presentationDetents([.medium])
        }
    }

    private var isFavorited: Bool { vm.isFavorited(in: detailScope) }

    private func toggleFavorite() {
        guard !vm.isRefreshing, !vm.favoriteMutationInFlight else { return }
        Haptics.impact()
        if isFavorited {
            Task { await vm.removeFavorite(gid: gallery.gid, token: gallery.token) }
        } else {
            let defaultSlot = AppSettings.shared.defaultFavSlot
            if defaultSlot == -1 {
                vm.addLocalFavorite(gallery: gallery)
            } else if defaultSlot >= 0 && defaultSlot <= 9 {
                Task { await vm.addFavorite(gid: gallery.gid, token: gallery.token, slot: defaultSlot) }
            } else {
                showFavoritePicker = true
            }
        }
    }

    private func requestDownload() {
        guard let downloadAction, [.enqueue, .resume, .retry].contains(downloadAction) else { return }
        if downloadAction == .enqueue {
            let downloadable = vm.detail?.info ?? gallery
            downloadSetup?(DownloadSetupRequest(galleries: [downloadable]) {
                Haptics.impact()
            })
            return
        }
        DownloadNetworkPrompt.request(in: $downloadNetworkConfirmation) {
            Haptics.impact()
            Task {
                await GalleryActionService.shared.download([gallery], placement: .existingOnly)
            }
        }
    }

    @ViewBuilder
    private var detailDownloadControl: some View {
        let action = downloadAction ?? .enqueue
        if action == .openReader {
            Menu {
                Button {
                    Haptics.tap()
                    openReader()
                } label: { Label("离线阅读", systemImage: "book") }
                Button(role: .destructive) {
                    Task { await prepareDownloadedFileRemoval() }
                } label: { Label("移除离线文件…", systemImage: "trash") }
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: EhSize.actionButtonHeight, height: EhSize.actionButtonHeight)
                    .background(EhColor.controlHighlight, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("管理下载，已下载")
            .accessibilityIdentifier("gallery-detail-download")
        } else {
            EhSquareIconButton(symbol: action.detailSymbol) {
                requestDownload()
            }
            .disabled(downloadAction == nil || !action.isActionable)
            .accessibilityLabel(Text(action.detailLabel))
            .accessibilityIdentifier("gallery-detail-download")
            #if os(macOS)
            .help(Text(action.detailLabel))
            #endif
        }
    }

    private func prepareDownloadedFileRemoval() async {
        let manager = AppDownloadRuntime.manager
        let root = manager.finishedDeletionRoot
        let tasks = await manager.getAllTasks()
        guard let task = tasks.first(where: { $0.gallery.gid == gallery.gid }),
              task.state == DownloadManager.stateFinish,
              root.path == manager.finishedDeletionRoot.path else { return }
        removalPrompt = DownloadRemovalPrompt(gid: task.gallery.gid, identity: task.recordIdentity, root: root)
    }

    private func similarityAction(_ target: GallerySimilarity?) -> some View {
        Button {
            guard let target else { return }
            let search: GalleryBrowseSearch = switch target {
            case .title(let title):
                .init(query: "\"\(title)\"")
            case .artist(let artist):
                .init(query: "artist:\(artist)", applying: .init(mode: .tag, cacheMode: SearchMode.tag.rawValue))
            case .uploader(let uploader):
                .init(query: uploader, applying: .init(mode: .uploader, cacheMode: SearchMode.uploader.rawValue))
            }
            openDetailChild(.related(search, title: "相似画廊"))
        } label: {
            Label("相似画廊", systemImage: "square.on.square")
                .font(EhFont.body)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(target == nil ? EhColor.textSecondary : EhColor.textThemeAccent)
        .disabled(target == nil)
        .padding(.horizontal, EhSpacing.page - 8)
        .accessibilityIdentifier("gallery-detail-similar")
    }

    // MARK: - Tags

    private var tagSection: some View {
        let showTranslations = AppSettings.shared.showTagTranslations
        let tagDb = EhTagDatabase.shared

        return VStack(alignment: .leading, spacing: 8) {
            Text("标签")
                .font(.headline)
                .padding(.horizontal)
                .padding(.top, 12)

            ForEach(vm.tags, id: \.groupName) { group in
                HStack(alignment: .top, spacing: 8) {
                    // 翻译 namespace (对齐 Android: ehTags.getTranslation("n:" + groupName))
                    // 注意：Android使用 "n:" 前缀表示rows命名空间的翻译
                    let nsKey = "rows:\(group.groupName)"
                    let nsTranslation = showTranslations ? tagDb.getTranslation(nsKey) : nil
                    // item_gallery_tag on `tagGroupBackgroundColor`: white text, round sides.
                    Text(nsTranslation ?? group.groupName)
                        .font(.caption.bold())
                        .foregroundStyle(EhColor.onPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(EhColor.tagGroupBackground))
                        .frame(width: 70, alignment: .trailing)

                    FlowLayout(spacing: 4) {
                        ForEach(group.tags, id: \.self) { tag in
                            // 翻译 tag (对齐 Android: ehTags.getTranslation(namespace:tag))
                            let fullTag = "\(group.groupName):\(tag)"
                            let tagTranslation = showTranslations ? tagDb.getTranslation(fullTag) : nil
                            // 对齐 Android: onTagClick → 推入新画廊列表到左侧导航栈
                            tagButton(label: tagTranslation ?? tag, fullTag: fullTag)
                        }
                    }
                }
                .padding(.horizontal)
            }
            
            // 调试信息：提示用户下载标签数据库
            if showTranslations && !tagDb.isLoaded {
                Text("在设置中更新标签翻译数据库。")
                    .font(.caption)
                    .foregroundStyle(EhColor.warning)
                    .padding(.horizontal)
            }
        }
        .padding(.bottom, 12)
    }

    /// 标签按钮 — Split/三栏布局: 推入左侧导航栈; iPhone compact: NavigationLink 推入当前栈
    @ViewBuilder
    private func tagButton(label: String, fullTag: String) -> some View {
        Group {
            if let workspaceNavigation {
                Button {
                    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.environment["EH_FIXTURE_EVICT_TAG_DETAIL"] == "1" {
                        GalleryCache.shared.removeDetail(gid: gallery.gid)
                    }
                    #endif
                    let scope = detailScope
                    guard workspaceIsActive, vm.hasCurrentDetail(scope) else { return }
                    if let route = tagRoute {
                        let source = route.origin.withGallery(gallery, tagGroups: vm.tags, context: scope.session)
                        let resolved = TagWorkspaceRoute(origin: source, tags: route.tags)
                        workspaceNavigation.open(resolved.descending(into: fullTag, extra: tagExtra, filters: tagFilters))
                    } else {
                        let source = tagOrigin.withGallery(gallery, tagGroups: vm.tags, context: scope.session)
                        workspaceNavigation.open(source.selecting(fullTag))
                    }
                } label: {
                    tagLabel(label)
                }
                .buttonStyle(.plain)
            } else if let tagNav = tagNavigationAction {
                // iPad/macOS Split 布局: 用 Button 推入左侧 content/sidebar 列的 NavigationStack
                Button {
                    tagNav.navigate(fullTag)
                } label: {
                    tagLabel(label)
                }
                .buttonStyle(.plain)
            } else {
                // iPhone compact: value-based NavigationLink 推入同一 NavigationStack
                // ★ 必须使用 value-based 而非 destination-based，避免与 galleryList 的
                //   NavigationLink(value: GalleryInfo) 混用导致路径混乱
                NavigationLink(value: TagSearchDestination(tag: fullTag)) {
                    tagLabel(label)
                }
                .buttonStyle(.plain)
            }
        }
        // 短按搜索，长按给出「订阅 / 屏蔽」——这两件事此前只能到「我的」页
        // 分别进两个二级页手动填标签名，而用户产生这个念头的时刻就是在这里
        // 看到某个标签的时候。
        .contextMenu {
            Button {
                let scope = SubscriptionTagStore.shared.scope
                Task { await subscribeTag(fullTag, in: scope) }
            } label: {
                Label("订阅这个标签", systemImage: "bell")
            }
            Button(role: .destructive) {
                blockTag(fullTag)
            } label: {
                Label("屏蔽这个标签", systemImage: "eye.slash")
            }
            Divider()
            Button {
                #if os(iOS)
                UIPasteboard.general.string = fullTag
                #else
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fullTag, forType: .string)
                #endif
                EhToast.success("已复制标签")
            } label: {
                Label("复制标签", systemImage: "doc.on.doc")
            }
        }
    }

    /// 订阅标签（加入「我的标签」，出现在订阅列表里）
    private func subscribeTag(_ fullTag: String, in scope: SubscriptionTagStore.Scope) async {
        let name = SubscriptionTagStore.canonicalName(fullTag)
        guard !name.isEmpty else { return }
        switch await SubscriptionTagStore.shared.add([name], in: scope) {
        case .confirmed: EhToast.success("已订阅「\(name)」")
        case .failed: EhToast.failure("订阅标签失败")
        case .busy: EhToast.failure("正在修改订阅标签")
        case .retired: break
        }
    }

    /// 屏蔽标签（写入本地过滤器，列表里带此标签的画廊会被挡掉）
    private func blockTag(_ fullTag: String) {
        let name = SubscriptionTagStore.canonicalName(fullTag)
        guard !name.isEmpty else { return }
        do {
            try GalleryFilterStore.shared.apply(.add(mode: 2, text: name))
            EhToast.success("已屏蔽「\(name)」")
        } catch {
            EhToast.failure("屏蔽标签失败")
            debugLog("[GalleryDetail] 屏蔽标签失败: \(error)")
        }
    }

    /// 标签 chip: item_gallery_tag, white text on `tagBackgroundColor` with round sides
    /// (RoundSideRectDrawable).
    private func tagLabel(_ text: String) -> some View {
        Text(text)
            .font(EhFont.caption)
            .foregroundStyle(EhColor.onPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(EhColor.tagBackground)
            }
    }

    // MARK: - Previews (对齐 Android: 使用网格布局显示预览)

    private func previewSection(_ previewSet: PreviewSet) -> some View {
        let previews: [PreviewItem]
        switch previewSet {
        case .large(let items):
            previews = items.map { PreviewItem(position: $0.position, type: .large(imageUrl: $0.imageUrl)) }
        case .normal(let items):
            previews = items.map { PreviewItem(position: $0.position, type: .normal($0)) }
        }

        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("预览")
                    .font(.headline)
                Spacer()
                // 查看全部预览按钮
                if vm.previewPages > 1 {
                    Button {
                        openDetailChild(.previews)
                    } label: {
                        Text("查看全部 (\(vm.detail?.info.pages ?? gallery.pages)张)")
                            .font(.subheadline)
                    }
                    .accessibilityIdentifier("gallery-detail-all-previews")
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            GalleryPreviewTileGrid(surface: .detail) {
                ForEach(previews.sorted { $0.position < $1.position }) { preview in
                    Button {
                        openReader(at: .page(preview.position))
                    } label: {
                        VStack(spacing: 4) {
                            GalleryPreviewArtwork(type: preview.type)
                            Text("\(preview.position + 1)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(preview.position + 1) 页预览")
                    .accessibilityIdentifier("gallery-detail-preview-\(preview.position + 1)")
                }
            }

            // ★ 底部额外的「查看全部」按钮 — 方便用户滚动到底部后直接点击
            if vm.previewPages > 1 {
                Button {
                    openDetailChild(.previews)
                } label: {
                    Text("查看全部预览 (\(vm.detail?.info.pages ?? gallery.pages)张)")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(EhColor.controlHighlight)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .padding(.horizontal)
            }
        }
        .padding(.bottom, 12)
    }

    // MARK: - Comments (对齐 Android: 默认显示前2条评论，每条最多5行)

    private var commentSection: some View {
        let maxShowCount = 2 // Android: maxShowCount = 2
        let displayComments = Array(vm.processedComments.prefix(maxShowCount))
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            Button {
                openDetailChild(.comments)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("评论").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if displayComments.isEmpty {
                        Text("暂无评论")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(displayComments) { comment in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(comment.user).font(.subheadline.bold())
                                    Spacer()
                                    Text(comment.time, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if comment.score != 0 {
                                        Text(comment.score > 0 ? "+\(comment.score)" : "\(comment.score)")
                                            .font(.caption2)
                                            .foregroundStyle(comment.score > 0 ? .green : .red)
                                    }
                                }
                                Text(comment.strippedBody).font(.subheadline).lineLimit(5)
                            }
                            .padding(.vertical, 4)
                        }
                        if vm.processedComments.count > maxShowCount || vm.hasMoreComments {
                            Text("更多评论").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gallery-detail-comments")
        }
        .padding(.bottom, 16)
    }

    // MARK: - Error

    /// 失败态与所有列表页共用 EhStateView。此前详情页是自己画的一套
    /// （largeTitle 图标 + .bordered 按钮），和列表页的失败界面长得不一样。
    private func errorSection(_ message: String) -> some View {
        EhStateView(
            kind: .error(title: "加载失败", message: message),
            primaryAction: ("重试", {
                Task { await vm.loadDetail(gid: gallery.gid, token: gallery.token) }
            })
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Helpers

    private func ratingIcon(index: Int, rating: Float) -> String {
        let fill = rating - Float(index)
        if fill >= 1.0 { return "star.fill" }
        if fill >= 0.5 { return "star.leadinghalf.filled" }
        return "star"
    }
}

// MARK: - ViewModel

/// Gallery identity and the committed account/site generation travel together.
struct GalleryDetailScope: Equatable {
    let gid: Int64
    let token: String
    let session: CloudFavoriteContext
}

/// A draft is only valid for the exact detail lifetime that opened it.
struct GalleryRatingRoute: Identifiable {
    let id = UUID()
    let scope: GalleryDetailScope
    fileprivate let lifetime: UUID
    let average: Float
}

@MainActor @Observable
class GalleryDetailViewModel {
    private(set) var isLoading = false
    private var detailLoadID: UUID?
    private var loadedDetailScope: GalleryDetailScope?
    var errorMessage: String?
    var detail: GalleryDetail?
    private(set) var favoriteMutationInFlight = false
    private var detailLifetime = UUID()
    private var ratingRequestID: UUID?
    var ratingPending: Bool { ratingRequestID != nil }
    /// Perf P0-5: 一次性读取阅读进度，避免 body 中读 UserDefaults
    var hasReadingProgress = false
    /// Perf P0-4: 预处理后的评论 (HTML 已剥离，避免 body 中执行 regex)
    var processedComments: [ProcessedComment] = []

    // MARK: - Processed Comment (Perf P0-4)

    /// 预处理后的评论结构体 — 在 loadDetail 成功后后台计算
    struct ProcessedComment: Identifiable {
        let id: Int64
        let user: String
        let time: Date
        let score: Int
        let strippedBody: String  // HTML 已剥离的纯文本
    }

    /// 预编译正则 (避免每次调用都重新编译)
    private static let htmlTagRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "<[^>]+>", options: [])
    }()

    /// 从 HTML 中剥离标签 — 使用预编译正则
    private static func stripHTML(_ html: String) -> String {
        guard let regex = htmlTagRegex else {
            return html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }
        let range = NSRange(html.startIndex..., in: html)
        return regex.stringByReplacingMatches(in: html, options: [], range: range, withTemplate: "")
    }

    // 从 GalleryDetail 导出的便捷属性
    var tags: [GalleryTagGroup] { detail?.tags ?? [] }
    var previewSet: PreviewSet? { detail?.previewSet }
    var previewPages: Int { detail?.previewPages ?? 0 }
    var comments: [GalleryComment] { detail?.comments.comments ?? [] }
    var hasMoreComments: Bool { detail?.comments.hasMore ?? false }
    var totalCommentsText: String {
        let count = comments.count
        if hasMoreComments {
            return "\(count)+"
        }
        return "\(count)"
    }
    var language: String? { detail?.language }
    var size: String? { detail?.size }
    var isRefreshing: Bool { isLoading && detail != nil }
    var canRefreshDetail: Bool { !isLoading && !ratingPending && !favoriteMutationInFlight }
    var hasGalleryCredentials: Bool { detail?.apiUid ?? -1 > 0 && !(detail?.apiKey.isEmpty ?? true) }

    /// 重置所有状态，准备加载新画廊 (修复 SwiftUI 视图复用导致显示旧数据的问题)
    func reset() {
        detailLoadID = nil
        loadedDetailScope = nil
        detailLifetime = UUID()
        ratingRequestID = nil
        isLoading = false
        errorMessage = nil
        detail = nil
        hasReadingProgress = false
        processedComments = []
    }

    func activate(_ scope: GalleryDetailScope, fetchDetail: ((String) async throws -> GalleryDetail)? = nil) async {
        guard !Task.isCancelled, isCurrentSession(scope), loadedDetailScope != scope else { return }
        reset()
        await loadDetail(gid: scope.gid, token: scope.token, fetchDetail: fetchDetail)
    }

    private func isCurrentSession(_ scope: GalleryDetailScope) -> Bool {
        scope.session == GalleryActionService.shared.cloudFavoriteContext
    }

    func loadDetail(
        gid: Int64, token: String, forceReload: Bool = false,
        fetchDetail: ((String) async throws -> GalleryDetail)? = nil
    ) async {
        guard !isLoading, !forceReload || canRefreshDetail else { return }
        let requestID = UUID()
        detailLoadID = requestID
        isLoading = true
        errorMessage = nil
        defer {
            if detailLoadID == requestID {
                detailLoadID = nil
                isLoading = false
            }
        }

        let scope = GalleryDetailScope(gid: gid, token: token,
                                       session: GalleryActionService.shared.cloudFavoriteContext)
        func isCurrent() -> Bool {
            !Task.isCancelled && detailLoadID == requestID && isCurrentSession(scope)
        }

        do {
            let result: GalleryDetail
            let isCached: Bool
            if !forceReload, let cached = GalleryCache.shared.getDetail(gid: gid), cached.info.token == token {
                result = cached
                isCached = true
            } else {
                let url = GalleryActionService.shared.galleryURL(gid: gid, token: token)
                isCached = false
                if let fetchDetail {
                    result = try await fetchDetail(url)
                } else {
                    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                    if let fixture = try await EhOfflineUIFixture.galleryRefreshResponse(gid: gid, forceReload: forceReload) {
                        result = fixture
                    } else {
                        result = try await EhAPI.shared.getGalleryDetail(url: url, forceReload: forceReload)
                    }
                    #else
                    result = try await EhAPI.shared.getGalleryDetail(url: url, forceReload: forceReload)
                    #endif
                }
            }
            guard isCurrent() else { return }
            guard result.info.gid == gid, result.info.token == token else {
                throw EhError.parseError("Unexpected gallery identity")
            }

            if !isCached {
                GalleryCache.shared.putDetail(result)
                if !result.tags.isEmpty {
                    try? EhDatabase.shared.saveGalleryTags(gid: gid, groups: result.tags)
                }
            }

            self.detail = isCached ? GalleryCache.shared.getDetail(gid: gid).flatMap {
                $0.info.token == token ? $0 : nil
            } ?? result : result
            loadedDetailScope = scope
            preprocessComments(self.detail?.comments.comments ?? result.comments.comments)
            checkReadingProgress(gid: gid)
            // Android records history when the detail loads (GalleryDetailScene
            // onGetGalleryDetailSuccess → EhDB.putHistoryInfo); its reader records none.
            let loaded = self.detail?.info ?? result.info
            Task { try? await ReadingHistoryStore.noteDetailLoaded(loaded) }
        } catch {
            guard isCurrent() else { return }
            if forceReload, detail != nil {
                EhToast.failure("刷新失败")
            } else {
                errorMessage = EhError.localizedMessage(for: error)
            }
        }
    }

    func isFavorited(in scope: GalleryDetailScope, cache: GalleryStatusCache = .shared) -> Bool {
        let detailCloudFavorite = hasCurrentDetail(scope) && (detail?.isFavorited ?? false)
        return cache.isLocallyFavorited(gid: scope.gid)
            || cache.isCloudFavorited(gid: scope.gid, fallback: detailCloudFavorite)
    }

    func addFavorite(gid: Int64, token: String, slot: Int) async {
        guard !favoriteMutationInFlight else { return }
        favoriteMutationInFlight = true
        defer { favoriteMutationInFlight = false }
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        do {
            try await actions.addFavorite(gid: gid, token: token, slot: slot, context: context)
            guard actions.isCurrentCloudFavoriteContext(context) else { return }
            Haptics.success()
        } catch {
            // The shared service reports failure without changing the existing heart.
        }
    }

    func addLocalFavorite(gallery: GalleryInfo) {
        guard !favoriteMutationInFlight else { return }
        GalleryActionService.shared.addLocalFavorite(gallery: gallery)
    }

    func removeFavorite(gid: Int64, token: String) async {
        guard !favoriteMutationInFlight else { return }
        favoriteMutationInFlight = true
        defer { favoriteMutationInFlight = false }
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        do {
            let location = try await actions.removeFavorite(gid: gid, token: token, context: context)
            if location == .cloud, !actions.isCurrentCloudFavoriteContext(context) { return }
            Haptics.impact()
        } catch {
            // The shared service reports failure without changing the existing heart.
        }
    }

    func updateComments(_ list: GalleryCommentList, scope: GalleryDetailScope) {
        let (gid, token) = (scope.gid, scope.token)
        guard isCurrentSession(scope), loadedDetailScope == scope,
              var current = detail, current.info.gid == gid, current.info.token == token else { return }
        current.comments = list
        detail = current
        if var cached = GalleryCache.shared.getDetail(gid: gid), cached.info.token == token {
            cached.comments = list
            GalleryCache.shared.putDetail(cached)
        }
        preprocessComments(list.comments)
    }

    // MARK: - Perf P0-4: 预处理评论 HTML

    /// 在 loadDetail 成功后调用 — 后台剥离 HTML 标签，View body 直接读取纯文本
    func preprocessComments(_ rawComments: [GalleryComment]) {
        processedComments = rawComments.map { comment in
            ProcessedComment(
                id: comment.id,
                user: comment.user,
                time: comment.time,
                score: comment.score,
                strippedBody: Self.stripHTML(comment.comment)
            )
        }
    }

    // MARK: - Perf P0-5: 一次性检查阅读进度

    /// 在 loadDetail 成功后调用 — 避免 body 每次重算时读 UserDefaults
    func checkReadingProgress(gid: Int64) {
        hasReadingProgress = ReaderProgressStore().savedPage(for: gid) != nil
    }

    func hasCurrentDetail(_ scope: GalleryDetailScope) -> Bool {
        loadedDetailScope == scope && isCurrentSession(scope)
    }

    func makeRatingRoute(for scope: GalleryDetailScope) -> GalleryRatingRoute? {
        guard hasCurrentDetail(scope), !isLoading, !ratingPending, hasGalleryCredentials,
              let detail else { return nil }
        return .init(scope: scope, lifetime: detailLifetime, average: detail.info.rating)
    }

    func rateGallery(
        _ route: GalleryRatingRoute, rating: Float, request: (() async throws -> RateResult)? = nil
    ) async {
        let scope = route.scope
        let (gid, token) = (scope.gid, scope.token)
        guard !Task.isCancelled, !isLoading, !ratingPending, route.lifetime == detailLifetime,
              hasCurrentDetail(scope), let detail, hasGalleryCredentials,
              let site = EhSite(rawValue: scope.session.siteID),
              rating.isFinite, (0.5...5).contains(rating), (rating * 2).rounded() == rating * 2 else { return }
        let requestID = UUID()
        ratingRequestID = requestID
        defer {
            if ratingRequestID == requestID { ratingRequestID = nil }
        }
        func isCurrent() -> Bool {
            !Task.isCancelled && ratingRequestID == requestID &&
                route.lifetime == detailLifetime && hasCurrentDetail(scope)
        }

        do {
            let result: RateResult
            if let request {
                result = try await request()
            } else {
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let fixture = try await EhOfflineUIFixture.galleryRatingResponse(gid: gid, rating: rating) {
                    result = fixture
                } else {
                    result = try await EhAPI.shared.rateGallery(apiUid: detail.apiUid, apiKey: detail.apiKey,
                        gid: gid, token: token, rating: rating, site: site)
                }
                #else
                result = try await EhAPI.shared.rateGallery(apiUid: detail.apiUid, apiKey: detail.apiKey,
                    gid: gid, token: token, rating: rating, site: site)
                #endif
            }
            guard isCurrent(), var current = self.detail else { return }
            guard result.rating.isFinite, (0.5...5).contains(result.rating), result.ratingCount >= 0 else {
                throw EhError.parseError("Invalid gallery rating result")
            }
            current.info.rating = result.rating
            current.ratingCount = result.ratingCount
            if var cached = GalleryCache.shared.getDetail(gid: gid) {
                if cached.info.token == token {
                    cached.info.rating = result.rating
                    cached.ratingCount = result.ratingCount
                    GalleryCache.shared.putDetail(cached)
                }
            } else {
                GalleryCache.shared.putDetail(current)
            }
            self.detail = current
            EhToast.success("已评分")
        } catch {
            guard isCurrent() else { return }
            EhToast.failure("评分失败")
        }
    }


}

// MARK: - FlowLayout (Tags)

struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(in: proposal.width ?? 300, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = layout(in: bounds.width, subviews: subviews)
        for (index, placement) in layout.placements.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + placement.offset.x, y: bounds.minY + placement.offset.y),
                proposal: placement.proposal
            )
        }
    }

    private struct Placement {
        let offset: CGPoint
        let proposal: ProposedViewSize
    }

    private func layout(in width: CGFloat, subviews: Subviews) -> (placements: [Placement], size: CGSize) {
        let limit = max(0, width)
        var placements: [Placement] = []
        var rowWidth: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxWidth: CGFloat = 0

        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            // Measure and place long tags using the same finite width so one
            // label cannot widen its containing vertical scroll view.
            let bounded = ideal.width > limit
            let proposal = bounded ? ProposedViewSize(width: limit, height: nil) : .unspecified
            let measured = bounded ? subview.sizeThatFits(proposal) : ideal
            let itemWidth = min(measured.width, limit)
            var x = placements.isEmpty || rowWidth == 0 ? 0 : rowWidth + spacing
            if x > 0, x + itemWidth > limit {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            placements.append(.init(offset: CGPoint(x: x, y: y), proposal: proposal))
            rowHeight = max(rowHeight, measured.height)
            rowWidth = x + itemWidth
            maxWidth = max(maxWidth, rowWidth)
        }

        return (placements, CGSize(width: maxWidth, height: y + rowHeight))
    }
}

/// A standalone black cover viewer, with the same aspect-fit and tap-to-close
/// behavior as the Android detail preview. There is no reader state to mutate.
private struct DetailCoverPreview: View {
    let url: URL
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Button(action: onClose) {
                    Color.black.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭封面预览")
                .accessibilityIdentifier("gallery-cover-preview-close")

                CachedAsyncImage(url: url, fixCoverLink: AppSettings.shared.fixThumbUrl,
                                 animatedContentMode: .fit,
                                 failureMessage: "封面加载失败") { image in
                    image.resizable()
                        .scaledToFit()
                        .accessibilityLabel("封面")
                        .accessibilityIdentifier("gallery-cover-preview-image")
                } placeholder: {
                    Color.clear
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .allowsHitTesting(false)
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .accessibilityAction(.escape, onClose)
        #if os(macOS)
        .onExitCommand(perform: onClose)
        #endif
    }
}

// MARK: - 精灵图预览视图

/// 处理精灵图（sprite sheet）预览的视图
/// 多个预览图片共用一张大图，通过 offsetX 裁剪显示不同部分
struct SpritePreviewView: View {
    let preview: NormalPreview
    var usesAndroidAspect = false

    /// 只保存**裁剪好**的那一小块，不再持有整张精灵图
    @State private var thumbnail: PlatformImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let thumbnail {
                #if os(iOS)
                let image = Image(uiImage: thumbnail)
                #else
                let image = Image(nsImage: thumbnail)
                #endif
                image.resizable().aspectRatio(
                    contentMode: usesAndroidAspect ? GalleryPreviewGridSurface.artworkMode(thumbnail.size) : .fill
                )
            } else {
                placeholderView
            }
        }
        // 用 .task 而不是 .onAppear: 视图消失时自动取消，滚动飞快时不会堆积任务
        .task(id: cacheIdentity) {
            guard thumbnail == nil, !didFail else { return }
            let image = await SpriteSheetCache.shared.thumbnail(
                urlString: preview.imageUrl,
                offsetX: preview.offsetX,
                offsetY: preview.offsetY,
                clipWidth: preview.clipWidth,
                clipHeight: preview.clipHeight
            )
            guard !Task.isCancelled else { return }
            if let image {
                thumbnail = image
            } else {
                didFail = true
            }
        }
    }

    /// 同一张精灵图的不同区域要各自缓存，身份要带上裁剪参数
    private var cacheIdentity: String {
        "\(preview.imageUrl)|\(preview.offsetX),\(preview.offsetY),\(preview.clipWidth),\(preview.clipHeight)"
    }

    private var placeholderView: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if didFail {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                }
            }
    }
}

// MARK: - FavoriteSlotPicker (对齐 Android FavoritesActivity 收藏夹选择器)

nonisolated enum FavoriteSlotPickerPurpose: Equatable {
    case addFavorite
    case moveToCloud

    var allowsLocalFolder: Bool { self == .addFavorite }
    var allowsRemember: Bool { self == .addFavorite }

    /// Nil is an intentional no-op (one-off moves and cancellation). The
    /// standard picker still clears an old default when Remember is off.
    func defaultSlotUpdate(selectedSlot: Int?, remember: Bool) -> Int? {
        guard allowsRemember, let selectedSlot else { return nil }
        return remember ? selectedSlot : -2
    }
}

struct FavoriteSlotPicker: View {
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    var purpose: FavoriteSlotPickerPurpose = .addFavorite

    /// 「记住这个收藏夹，下次不再询问」。
    ///
    /// 对齐 Android CommonOperations.addToFavorites：它用的是
    /// ListCheckBoxDialogBuilder，勾选后把所选 slot 存进 defaultFavSlot，
    /// 之后收藏直接落到那个夹子不再弹窗；不勾则把默认清成 INVALID。
    /// 我们此前完全没有这个开关，用户每次收藏都要选一遍。
    @State private var remember = false

    private func finish(_ slot: Int?) {
        if let update = purpose.defaultSlotUpdate(selectedSlot: slot, remember: remember) {
            AppSettings.shared.defaultFavSlot = update
        }
        if let slot {
            onSelect(slot)
        } else {
            onCancel()
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // 本地收藏 (对齐 Android FAV_CAT_LOCAL = -1)
                if purpose.allowsLocalFolder {
                    Button {
                        finish(-1)
                    } label: {
                        HStack {
                            Image(systemName: "internaldrive")
                                .foregroundStyle(.secondary)
                            Text("本地收藏")
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                    }
                }

                // 云端收藏 0-9 (对齐 Android favCatArray)
                ForEach(0..<10) { slot in
                    Button {
                        finish(slot)
                    } label: {
                        HStack {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(favSlotColor(slot))
                            Text(AppSettings.shared.favCatName(slot))
                                .foregroundStyle(.primary)
                            Spacer()
                            let count = AppSettings.shared.favCount(slot)
                            if count > 0 {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                                    .font(.subheadline)
                            }
                        }
                    }
                }

                if purpose.allowsRemember {
                    Section {
                        Toggle("记住这个收藏夹，下次不再询问", isOn: $remember)
                    } footer: {
                        Text("后续收藏将加入所选收藏夹。可在「我的 → 设置 → 收藏」恢复「每次询问」。")
                    }
                }
            }
            .navigationTitle("选择收藏夹")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { finish(nil) }
                }
            }
        }
    }

    static func favSlotColor(_ slot: Int) -> Color {
        let colors: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .brown, .gray]
        return slot >= 0 && slot < colors.count ? colors[slot] : .secondary
    }

    private func favSlotColor(_ slot: Int) -> Color {
        Self.favSlotColor(slot)
    }
}

private extension GalleryDetailDownloadAction {
    var detailLabel: String {
        switch self {
        case .enqueue: "下载"
        case .resume: "继续下载"
        case .retry: "重试下载"
        case .queued: "等待下载"
        case .downloading: "下载中"
        case .openReader: "已下载，打开阅读器"
        }
    }

    var detailSymbol: String {
        switch self {
        case .enqueue: "arrow.down.circle"
        case .resume: "play.circle"
        case .retry: "arrow.clockwise.circle"
        case .queued: "clock"
        case .downloading: "arrow.down.circle.fill"
        case .openReader: "checkmark.circle.fill"
        }
    }
}

