//
//  GalleryDetailView.swift
//  ehviewer apple
//
//  Android GalleryDetailScene (scene_gallery_detail.xml, docs/android-spec/detail.md A):
//  page states, then header / info / actions / tags / comments / previews in one scroll
//  view. The blocks are drawn in GalleryDetailHeader.swift and GalleryDetailBlocks.swift.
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
    @Environment(\.galleryViewportSize) private var viewport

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
    @State private var ratingRoute: GalleryRatingRoute?
    @State private var showFavoritePicker = false
    @State private var resourceRoute: GalleryResourceRoute?
    @State private var dialog: DetailDialog?
    @State private var showsMenu = false
    @State private var tagPush: TagSearchDestination?
    /// Whether the scroll view still shows the header band under the back arrow.
    @State private var backOverBand = true
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    #if os(macOS)
    @Environment(\.ehMacWorkspaceCommandGate) private var macCommandGate
    @State private var macDetailVisible = false

    private var canUseMacGalleryCommands: Bool {
        guard macDetailVisible, workspaceIsActive, macCommandGate.allows() else { return false }
        guard readerLaunch == nil, navigation.isIdle, ratingRoute == nil, !showFavoritePicker else {
            return false
        }
        return coverPreview == nil && resourceRoute == nil && dialog == nil
    }

    private var macGalleryCommands: MacGalleryCommands? {
        guard canUseMacGalleryCommands else { return nil }
        let download: (() -> Void)? = downloadAction == .enqueue ? { if canUseMacGalleryCommands { requestDownload() } } : nil
        let favorite: (() -> Void)? = vm.isRefreshing ? nil : { if canUseMacGalleryCommands { toggleFavorite() } }
        return MacGalleryCommands(download: download, favorite: favorite)
    }
    #endif

    /// The AlertDialogs this scene opens (GalleryDetailScene, GalleryListSceneDialog).
    private enum DetailDialog: Identifiable {
        case tag(String)
        case filterTag(String)
        case filterUploader(String)
        case removeDownload(gid: Int64, identity: UUID, root: URL)

        var id: String {
            switch self {
            case .tag(let tag): "tag-\(tag)"
            case .filterTag(let tag): "filter-tag-\(tag)"
            case .filterUploader(let uploader): "filter-uploader-\(uploader)"
            case .removeDownload(let gid, _, _): "remove-\(gid)"
            }
        }
    }

    /// 标签点击导航动作 — 在 Split/三栏布局中将标签列表推入左侧栏
    @Environment(\.tagNavigationAction) private var tagNavigationAction
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.ehSceneChrome) private var sceneChrome
    @Environment(\.ehSceneNavigation) private var sceneNavigation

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

    private var keyline: CGFloat { GalleryKeyline.margin(viewport: viewport) }

    // MARK: - Page states (A.3)

    private enum PageState: Equatable {
        /// STATE_NORMAL, and STATE_REFRESH_HEADER (header from the list's GalleryInfo,
        /// spinner below it) while the detail is not loaded yet.
        case content
        /// STATE_REFRESH: the whole-page spinner.
        case refreshing
        /// STATE_FAILED: the tip with the readable error; a tap retries.
        case failed(String)
    }

    /// Opened from a list row the header is known at once; from a bare gid/token it is not.
    private var hasListInfo: Bool {
        gallery.title?.isEmpty == false || gallery.titleJpn?.isEmpty == false || gallery.thumb?.isEmpty == false
    }

    /// iOS keeps a header it already has: a failed load under a list row's header shows the
    /// tip below the header instead of over the page (Android shows STATE_FAILED either way),
    /// so a gallery read before stays readable offline.
    private var pageState: PageState {
        if vm.detail != nil { return vm.isRefreshing ? .refreshing : .content }
        if hasListInfo { return .content }
        if let error = vm.errorMessage { return .failed(error) }
        return .refreshing
    }

    var body: some View {
        let state = pageState
        ZStack {
            scrollContent
                .opacity(state == .content ? 1 : 0)
                .allowsHitTesting(state == .content)
                .accessibilityHidden(state != .content)
            switch state {
            case .content: EmptyView()
            case .refreshing:
                ProgressView().controlSize(.large)
            case .failed(let message):
                failureTip(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground)
        #if os(iOS)
        .overlay(alignment: .topLeading) { backButton(onBand: state == .content && backOverBand) }
        #endif
        .overlayPreferenceValue(GalleryDetailMenuAnchor.self) { anchor in
            menuOverlay(anchor)
        }
        .galleryDialog(item: $dialog) { dialogView($0) }
        .galleryDialog(item: $ratingRoute) { ratingDialog($0) }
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
        .ehStackDestination(item: $tagPush) { GalleryListView(mode: .tag(keyword: $0.tag), isPushed: true) }
        #if os(iOS)
        .onChange(of: navigation.child) { _, child in openChildScene(child) }
        // GalleryDetailScene is not a ToolbarScene: no bar, no tab bar.
        .ehHidesTabBar()
        .toolbar(.hidden, for: .navigationBar)
        .enableEdgeSwipeBack(sceneNavigation == nil)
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
        .onChange(of: detailScope) { _, scope in
            if ratingRoute?.scope != scope { ratingRoute = nil }
        }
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
        .sheet(item: $resourceRoute) { route in
            switch route {
            case .torrent(let gid, let token, let url):
                TorrentListView(gid: gid, token: token, torrentUrl: url)
            case .archive(let gid, let token, let url, let purpose):
                ArchiveDownloadView(gid: gid, token: token, archiveUrl: url, purpose: purpose)
            }
        }
    }

    // MARK: - Scroll content (gallery_detail_content.xml)

    private var scrollContent: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    // The arrow keeps the band's white while the band is still under it.
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.frame(in: .scrollView).maxY > 48
                    } action: { over in
                        backOverBand = over
                    }
                if let detail = vm.detail {
                    belowHeader(detail)
                } else if let error = vm.errorMessage, !vm.isLoading {
                    failureTip(error)
                        .padding(.vertical, keyline)
                        .frame(maxWidth: .infinity)
                } else {
                    // gallery_detail_progress: the spinner below the header.
                    ProgressView()
                        .controlSize(.large)
                        .padding(keyline)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func belowHeader(_ detail: GalleryDetail) -> some View {
        // `below_header`: a divider between visible blocks only (`showDividers=middle`).
        VStack(spacing: 0) {
            infoBlock(detail)
            GalleryDetailDivider(keyline: keyline)
            actionsBlock(detail)
            GalleryDetailDivider(keyline: keyline)
            tagsBlock
            if AppSettings.shared.showGalleryComment {
                GalleryDetailDivider(keyline: keyline)
                GalleryDetailCommentsBlock(comments: vm.processedComments, keyline: keyline) {
                    openDetailChild(.comments)
                }
            }
            GalleryDetailDivider(keyline: keyline)
            previewsBlock
        }
    }

    // MARK: - Header (A.4)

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

    private var headerCategory: EhCategory? {
        let category = vm.detail?.info.category ?? gallery.category
        guard category.rawValue > 0, category.rawValue.nonzeroBitCount == 1,
              EhCategory.all.contains(category) else { return nil }
        return category
    }

    private var headerUploader: String? {
        guard let uploader = vm.detail?.info.uploader ?? gallery.uploader,
              !ListUrlBuilder.sanitizeKeyword(uploader).isEmpty else { return nil }
        return uploader
    }

    private var header: some View {
        let info = headerGallery
        let copyable = vm.detail?.info.title.flatMap { $0.isEmpty ? nil : $0 }
        let download = downloadText
        return GalleryDetailHeader(
            content: .init(
                title: info.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle),
                copyableTitle: copyable,
                uploader: headerUploader,
                category: headerCategory,
                coverURL: detailCoverURL,
                downloadText: download,
                downloadAccessibility: download,
                downloadEnabled: downloadAction != nil,
                hasNewVersions: vm.detail?.newVersions.isEmpty == false),
            actions: .init(
                cover: { if let url = detailCoverURL { coverPreview = CoverPreview(url: url) } },
                coverAccepted: coverAccepted,
                title: {
                    guard let copyable else { return }
                    GalleryActionService.shared.copyGalleryText(copyable)
                    EhToast.success("已复制到剪切板")
                },
                uploader: {
                    guard let uploader = headerUploader else { return }
                    openDetailChild(.related(
                        .init(query: uploader,
                              applying: .init(mode: .uploader, cacheMode: SearchMode.uploader.rawValue)),
                        title: uploader))
                },
                blockUploader: {
                    guard let uploader = headerUploader, workspaceIsActive else { return }
                    dialog = .filterUploader(uploader)
                },
                category: {
                    guard let category = headerCategory else { return }
                    openDetailChild(.related(.init(query: "", applying: .init(category: category.rawValue)),
                                             title: category.displayName))
                },
                menu: { if workspaceIsActive { showsMenu = true } },
                newVersions: {
                    if workspaceIsActive, let versions = vm.detail?.newVersions { navigation.showVersions(versions) }
                },
                download: requestDownload,
                read: {
                    Haptics.tap()
                    // Android passes no page: the reader resumes its saved page.
                    openReader()
                }))
    }

    private func coverAccepted(_ url: URL, _ receipt: ThumbnailReceipt) {
        let context = GalleryActionService.shared.cloudFavoriteContext
        let fixCoverLink = AppSettings.shared.fixThumbUrl
        guard url == detailCoverURL else { return }
        displayedCover = DisplayedCover(source: url, context: context, fixCoverLink: fixCoverLink, receipt: receipt)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        EhOfflineUIFixture.seedPreferredCoverAfterFallbackDisplay(receipt)
        #endif
    }

    #if os(iOS)
    /// iOS has no Back key: one arrow over the band's top-left corner, white like the
    /// band's other icons, drawn in `drawableColorPrimary` once the page scrolls past it.
    private func backButton(onBand: Bool) -> some View {
        Button(action: goBack) {
            Image("v_arrow_left_dark_x24")
                .renderingMode(.template)
                .foregroundStyle(onBand ? EhColor.onPrimary : EhColor.drawablePrimary)
                .shadow(color: .black.opacity(onBand ? 0.35 : 0), radius: 2)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("gallery-detail-back")
    }
    #endif

    /// The popup menu (A.4.3), anchored over the three-dot button.
    @ViewBuilder
    private func menuOverlay(_ anchor: Anchor<CGRect>?) -> some View {
        if showsMenu, let anchor {
            GeometryReader { proxy in
                let frame = proxy[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showsMenu = false }
                        .accessibilityHidden(true)
                    menu
                        .fixedSize()
                        .alignmentGuide(.leading) { $0[.trailing] - frame.maxX }
                        .alignmentGuide(.top) { _ in -frame.minY }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var menu: some View {
        let url = canonicalGalleryURL(for: gallery)
        return GalleryPopupMenu(items: [
            .init(title: "刷新", identifier: "gallery-detail-refresh",
                  enabled: vm.canRefreshDetail && url != nil) {
                showsMenu = false
                Task { await vm.loadDetail(gid: gallery.gid, token: gallery.token, forceReload: true) }
            },
            .init(title: "在其他应用中打开", identifier: "gallery-detail-browser", enabled: url != nil) {
                showsMenu = false
                guard let url else { return }
                #if os(iOS)
                UIApplication.shared.open(url)
                #else
                NSWorkspace.shared.open(url)
                #endif
            },
        ], identifier: "gallery-detail-menu")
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

    // MARK: - Info (A.5)

    private func infoBlock(_ detail: GalleryDetail) -> some View {
        let pages = detail.info.pages > 0 ? detail.info.pages : gallery.pages
        let start = vm.readingStartPage
        return GalleryDetailInfoBlock(
            language: detail.language ?? "",
            // GalleryDetailScene.bindViewSecond: "<start+1>/<pages>P", or "0/<pages>P" unread.
            pages: start > 0 ? "\(start + 1)/\(pages)P" : "0/\(pages)P",
            size: detail.size ?? "",
            favoriteCount: detail.favoriteCount,
            posted: detail.info.posted ?? "",
            keyline: keyline
        ) { openDetailChild(.metadata) }
    }

    // MARK: - Actions (A.6)

    private func actionsBlock(_ detail: GalleryDetail) -> some View {
        let favorite = GalleryDetailActionsBlock.Favorite(
            isFavorited: isFavorited, label: favoriteLabel(detail),
            enabled: !vm.isRefreshing && !vm.favoriteMutationInFlight,
            toggle: toggleFavorite,
            pickFolder: { showFavoritePicker = true })
        let rateEnabled = vm.hasCurrentDetail(detailScope) && !vm.ratingPending && !vm.isRefreshing
        let torrentURL: String? = detail.torrentUrl.flatMap { $0.isEmpty ? nil : $0 }
        let torrent: () -> Void = {
            guard resourceRoute == nil else { return }
            resourceRoute = .torrent(gid: gallery.gid, token: gallery.token, url: torrentURL)
        }
        var similar: (() -> Void)?
        if let target = GallerySimilarity.resolve(detail) { similar = { openSimilar(target) } }
        var coverSearch: (() -> Void)?
        if detail.info.gid > 0, detailCoverURL != nil { coverSearch = { openCoverSearch() } }
        return GalleryDetailActionsBlock(
            favorite: favorite,
            rate: rate,
            rateEnabled: rateEnabled,
            shareURL: shareURL(for: detail.info),
            torrentCount: detail.torrentCount,
            torrent: torrent,
            archive: { showArchive(detail, purpose: .archive) },
            hath: { showArchive(detail, purpose: .hath) },
            similar: similar,
            coverSearch: coverSearch,
            coverSearchEnabled: currentDisplayedCover != nil,
            rating: detail.info.rating,
            ratingCount: detail.ratingCount,
            showsRating: AppSettings.shared.showGalleryRating,
            keyline: keyline)
    }

    private var isFavorited: Bool { vm.isFavorited(in: detailScope) }

    /// Folder name when favourited, 本地收藏 when only local, else 未收藏.
    private func favoriteLabel(_ detail: GalleryDetail) -> String {
        let cache = GalleryStatusCache.shared
        if cache.isCloudFavorited(gid: gallery.gid, fallback: vm.hasCurrentDetail(detailScope) && detail.isFavorited) {
            if let slot = cache.cloudSlot(gid: gallery.gid), slot >= 0 { return AppSettings.shared.favCatName(slot) }
            if let name = detail.info.favoriteName, !name.isEmpty { return name }
            if detail.info.favoriteSlot >= 0 { return AppSettings.shared.favCatName(detail.info.favoriteSlot) }
        }
        return cache.isLocallyFavorited(gid: gallery.gid) ? "本地收藏" : "未收藏"
    }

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

    private func rate() {
        guard vm.hasCurrentDetail(detailScope) else { return }
        if let route = vm.makeRatingRoute(for: detailScope) {
            ratingRoute = route
        } else if !vm.hasGalleryCredentials {
            EhToast.info("请先登录")
        }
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

    private func showArchive(_ detail: GalleryDetail, purpose: ArchiveDownloadView.Purpose) {
        guard resourceRoute == nil else { return }
        guard vm.hasGalleryCredentials else { EhToast.info("请先登录"); return }
        guard let url = detail.archiveUrl, !url.isEmpty else {
            EhToast.info("没有压缩包")
            return
        }
        resourceRoute = .archive(gid: gallery.gid, token: gallery.token, url: url, purpose: purpose)
    }

    private func openSimilar(_ target: GallerySimilarity) {
        let search: GalleryBrowseSearch = switch target {
        case .title(let title):
            .init(query: "\"\(title)\"")
        case .artist(let artist):
            .init(query: "artist:\(artist)", applying: .init(mode: .tag, cacheMode: SearchMode.tag.rawValue))
        case .uploader(let uploader):
            .init(query: uploader, applying: .init(mode: .uploader, cacheMode: SearchMode.uploader.rawValue))
        }
        openDetailChild(.related(search, title: "相似画廊"))
    }

    private func openCoverSearch() {
        guard let cover = currentDisplayedCover else { return }
        openDetailChild(.coverSearch(.init(receipt: cover.receipt, site: GallerySiteSession.effectiveSite,
                                           context: cover.context)))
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

    // MARK: - Download and read (A.4.1, A.4.4)

    /// The download button follows the queue state (GalleryDetailScene.updateDownloadText).
    private var downloadText: String {
        switch downloadAction {
        case .enqueue?, nil: "下载"
        case .resume?: "未启动"
        case .queued?: "等待中"
        case .downloading?: "下载中"
        case .openReader?: "已下载"
        case .retry?: "失败"
        }
    }

    private func openReader(at position: ReaderLaunch.Position = .resume) {
        guard workspaceIsActive, navigation.isIdle, readerLaunch == nil else { return }
        readerLaunch = ReaderLaunch(gid: gallery.gid, token: gallery.token,
                                    pages: vm.detail?.info.pages ?? gallery.pages,
                                    previewSet: vm.detail?.previewSet, position: position)
    }

    /// Not in the queue: start a download. In it, in any state: offer to remove it.
    private func requestDownload() {
        guard let downloadAction, workspaceIsActive else { return }
        if downloadAction == .enqueue {
            let downloadable = vm.detail?.info ?? gallery
            downloadSetup?(DownloadSetupRequest(galleries: [downloadable]) {
                Haptics.impact()
            })
            return
        }
        Task { await prepareDownloadRemoval() }
    }

    private func prepareDownloadRemoval() async {
        let manager = AppDownloadRuntime.manager
        let root = manager.finishedDeletionRoot
        let tasks = await manager.getAllTasks()
        guard let task = tasks.first(where: { $0.gallery.gid == gallery.gid }),
              root.path == manager.finishedDeletionRoot.path else { return }
        dialog = .removeDownload(gid: task.gallery.gid, identity: task.recordIdentity, root: root)
    }

    // MARK: - Tags (A.7)

    private var tagsBlock: some View {
        let showTranslations = AppSettings.shared.showTagTranslations
        let tagDb = EhTagDatabase.shared
        let groups = vm.tags.map { group in
            GalleryDetailTagsBlock.Group(
                id: group.groupName,
                // The namespace row translation (Android `n:<group>`, "rows:" in the iOS database).
                namespace: (showTranslations ? tagDb.getTranslation("rows:\(group.groupName)") : nil) ?? group.groupName,
                tags: group.tags.map { tag in
                    let fullTag = "\(group.groupName):\(tag)"
                    return .init(id: fullTag, label: (showTranslations ? tagDb.getTranslation(fullTag) : nil) ?? tag)
                })
        }
        return GalleryDetailTagsBlock(groups: groups, keyline: keyline, tap: openTag) { fullTag in
            if workspaceIsActive { dialog = .tag(fullTag) }
        }
    }

    private func openTag(_ fullTag: String) {
        if let workspaceNavigation {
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
        } else if let tagNavigationAction {
            tagNavigationAction.navigate(fullTag)
        } else {
            tagPush = TagSearchDestination(tag: fullTag)
        }
    }

    /// GalleryListSceneDialog.showTagLongPressDialog's title: `<中文名>(<group:tag>)`.
    private func tagDialogTitle(_ fullTag: String) -> String {
        guard AppSettings.shared.showTagTranslations else { return fullTag }
        let db = EhTagDatabase.shared
        let parts = fullTag.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return fullTag }
        let namespace = db.getTranslation("rows:\(parts[0])") ?? parts[0]
        let tag = db.getTranslation(fullTag) ?? parts[1]
        return "\(namespace):\(tag)(\(fullTag))"
    }

    private func subscribeTag(_ fullTag: String, hidden: Bool) {
        let name = SubscriptionTagStore.canonicalName(fullTag)
        guard !name.isEmpty else { return }
        let scope = SubscriptionTagStore.shared.scope
        Task {
            switch await SubscriptionTagStore.shared.add([name], in: scope, hidden: hidden) {
            case .confirmed: EhToast.success(hidden ? "已排除「\(name)」" : "已订阅「\(name)」")
            case .failed: EhToast.failure("修改订阅标签失败")
            case .busy: EhToast.failure("正在修改订阅标签")
            case .retired: break
            }
        }
    }

    private func addFilter(mode: Int, text: String) {
        do {
            try GalleryFilterStore.shared.apply(.add(mode: mode, text: text))
            EhToast.success("已添加屏蔽项")
        } catch {
            EhToast.failure("添加屏蔽项失败")
            debugLog("[GalleryDetail] 添加屏蔽项失败: \(error)")
        }
    }

    private func copyTag(_ fullTag: String) {
        #if os(iOS)
        UIPasteboard.general.string = fullTag
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullTag, forType: .string)
        #endif
        EhToast.success("标签已复制")
    }

    // MARK: - Dialogs

    @ViewBuilder
    private func dialogView(_ dialog: DetailDialog) -> some View {
        let close = { self.dialog = nil }
        switch dialog {
        case .tag(let fullTag):
            let copy = GalleryDialogButton(title: "复制", identifier: "gallery-tag-copy") { close(); copyTag(fullTag) }
            let signedIn = AccountProfileStore.shared.isSignedIn
            GalleryAlertDialog(
                title: tagDialogTitle(fullTag),
                items: [
                    .init(title: "查看定义", identifier: "gallery-tag-definition") {
                        close()
                        let tag = fullTag.split(separator: ":", maxSplits: 1).last.map(String.init) ?? fullTag
                        if let url = URL(string: EhURL.tagDefinitionUrl(tag: tag)) {
                            #if os(iOS)
                            UIApplication.shared.open(url)
                            #else
                            NSWorkspace.shared.open(url)
                            #endif
                        }
                    },
                    .init(title: "添加屏蔽项", identifier: "gallery-tag-filter") { self.dialog = .filterTag(fullTag) },
                ],
                neutral: signedIn ? copy : nil,
                negative: signedIn
                    ? .init(title: "订阅", identifier: "gallery-tag-watch") { close(); subscribeTag(fullTag, hidden: false) }
                    : copy,
                positive: signedIn
                    ? .init(title: "排除", identifier: "gallery-tag-hide") { close(); subscribeTag(fullTag, hidden: true) }
                    : nil,
                identifier: "gallery-tag-dialog", onCancel: close)
        case .filterTag(let fullTag):
            GalleryAlertDialog(
                message: "屏蔽标签“\(fullTag)”？",
                positive: .init(title: "确定", identifier: "gallery-filter-confirm") {
                    close()
                    let name = SubscriptionTagStore.canonicalName(fullTag)
                    if !name.isEmpty { addFilter(mode: 2, text: name) }
                },
                identifier: "gallery-filter-dialog", onCancel: close)
        case .filterUploader(let uploader):
            GalleryAlertDialog(
                message: "屏蔽上传者“\(uploader)”？",
                negative: .init(title: "取消", action: close),
                positive: .init(title: "确定", identifier: "gallery-filter-confirm") {
                    close()
                    addFilter(mode: 1, text: uploader)
                },
                identifier: "gallery-filter-dialog", onCancel: close)
        case .removeDownload(let gid, let identity, let root):
            GalleryAlertDialog(
                title: "移除下载项",
                message: "从下载列表移除 \(headerGallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle)) ？",
                negative: .init(title: "取消", identifier: "gallery-download-remove-cancel", action: close),
                positive: .init(title: "确定", identifier: "gallery-download-remove-confirm") {
                    close()
                    Task {
                        let outcome = await AppDownloadRuntime.manager.deleteConfirmedDownloads(
                            matching: [gid: identity], in: root, withFiles: false)
                        outcome.reportFailure()
                    }
                },
                identifier: "gallery-download-remove-dialog", onCancel: close)
        }
    }

    // MARK: - Previews (A.9)

    private var previewsBlock: some View {
        let items: [PreviewItem] = switch vm.previewSet {
        case .large(let previews)?:
            previews.map { PreviewItem(position: $0.position, type: .large(imageUrl: $0.imageUrl)) }
        case .normal(let previews)?:
            previews.map { PreviewItem(position: $0.position, type: .normal($0)) }
        case nil:
            []
        }
        return GalleryDetailPreviewsBlock(
            previews: items.sorted { $0.position < $1.position },
            previewPages: vm.previewPages,
            keyline: keyline,
            open: { if vm.previewSet != nil { openDetailChild(.previews) } },
            read: { openReader(at: .page($0)) })
    }

    // MARK: - Failure tip (scene_gallery_detail.xml `tip`)

    private func failureTip(_ message: String) -> some View {
        Button {
            Task { await vm.loadDetail(gid: gallery.gid, token: gallery.token) }
        } label: {
            VStack(spacing: 8) {
                Image("big_sad_pandroid")
                    .renderingMode(.template)
                    .foregroundStyle(EhColor.drawableSecondary)
                Text(verbatim: message)
                    .font(.system(size: 18))
                    .foregroundStyle(EhColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 228)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-detail-tip")
    }
}
