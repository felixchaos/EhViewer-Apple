//
//  GalleryPreviewsView.swift
//  ehviewer apple
//
//  GalleryPreviewsScene: a ContentLayout of the gallery's preview pages.
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings

/// GalleryPreviewsScene: Toolbar 画廊预览 with the 跳页 action over a ContentLayout. The first
/// page loads behind the progress view; the next page loads at the bottom and the page before
/// the first shown one on a pull at the top; a cell opens the reader at its image.
struct GalleryPreviewsView: View {
    private let sourceScope: GalleryDetailScope
    private var gid: Int64 { sourceScope.gid }
    private var token: String { sourceScope.token }
    private var sourceIsCurrent: Bool {
        sourceScope.session == GalleryActionService.shared.cloudFavoriteContext
    }
    let galleryPages: Int
    let initialPreviewSet: PreviewSet

    @State private var model: GalleryPreviewsModel
    /// The preview position at the top of the grid (getPageForTop).
    @State private var scrollPosition: Int?
    @State private var isPulling = false
    @State private var goToDraft: Int?
    @State private var readerLaunch: ReaderLaunch?

    init(scope: GalleryDetailScope, galleryPages: Int, initialPreviewSet: PreviewSet) {
        sourceScope = scope
        self.galleryPages = galleryPages
        self.initialPreviewSet = initialPreviewSet
        _model = State(initialValue: GalleryPreviewsModel(fetch: Self.fetcher(scope: scope)))
    }

    var body: some View {
        content
            // Only refresh for the first time (mHasFirstRefresh).
            .task { model.firstRefresh() }
            .onChange(of: model.scrollRequest) { _, request in
                guard let request else { return }
                // A binding set to its own value does not scroll.
                scrollPosition = nil
                DispatchQueue.main.async { scrollPosition = request.position }
            }
            .ehPushedPageHeader("画廊预览") {
                Button(action: openGoTo) {
                    EhDrawableIcon("v_go_to_dark_x24")
                }
                .accessibilityLabel("跳页")
                .accessibilityIdentifier("gallery-preview-batch-open")
            }
            .ehWindowOverlay(isPresented: goToDraft != nil) { goToDialog }
            .ehReaderModal($readerLaunch)
    }

    // MARK: ContentLayout

    @ViewBuilder
    private var content: some View {
        switch model.shown {
        case .progress:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("gallery-previews-progress")
        case .tip(let text):
            EhTip(text: text, identifier: "gallery-previews-tip") { model.refresh() }
        case .content:
            grid
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(spacing: 0) {
                GalleryPreviewTileGrid(surface: .full) {
                    ForEach(model.previews) { preview in
                        previewItem(preview)
                    }
                }
                .padding(.vertical, 4)
                // RefreshLayout.isAlmostBottom: the next page loads when the end comes into view.
                GalleryPreviewsFooterTrigger(page: model.endPage) { model.footerRefreshIfAlmostBottom() }
            }
        }
        .scrollPosition(id: $scrollPosition, anchor: .top)
        .refreshable {
            isPulling = true
            await model.headerRefresh()
            isPulling = false
        }
        .modifier(GalleryPreviewsFooterPull { model.footerPull() })
        // RefreshLayout's header and footer progress when go to, not a pull, started them.
        .overlay(alignment: .top) {
            if model.headerRefreshing && !isPulling {
                ProgressView().padding(12).accessibilityIdentifier("gallery-previews-header-progress")
            }
        }
        .overlay(alignment: .bottom) {
            if model.footerRefreshing {
                ProgressView().padding(12).accessibilityIdentifier("gallery-previews-footer-progress")
            }
        }
        .accessibilityIdentifier("gallery-previews-grid")
    }

    // MARK: 跳页

    /// action_go_to: only with pages and while the grid is shown (pages > 0 && canGoTo).
    private func openGoTo() {
        guard model.pages > 0, model.canGoTo else { return }
        goToDraft = model.page(forTopPosition: scrollPosition) + 1
    }

    /// dialog_go_to.xml in an AlertDialog titled 跳页: 1, a slider over the preview pages and
    /// their count; OK only, a tap outside cancels.
    private var goToDialog: some View {
        let pages = model.pages
        let draft = Binding(get: { goToDraft ?? 1 }, set: { goToDraft = $0 })
        return EhAlertDialog(title: "跳页", identifier: "gallery-preview-go-to",
                             buttons: [EhDialogButton("确定", identifier: "gallery-preview-batch-apply") {
                                 let page = draft.wrappedValue - 1
                                 if page >= 0 && page < pages {
                                     goToDraft = nil
                                     model.goTo(page)
                                 } else {
                                     EhToast.failure("越界")
                                 }
                             }],
                             onCancel: { goToDraft = nil }) {
            // 16 above and at the sides; the page numbers are plain TextViews (14sp, primary).
            HStack(spacing: 0) {
                Text(verbatim: "1").frame(width: 32)
                EhSlider(range: 1...max(1, pages), value: draft, accessibilityLabel: "跳页",
                         accessibilityValue: "\(draft.wrappedValue)")
                    .accessibilityIdentifier("gallery-preview-batch-slider")
                Text(verbatim: "\(pages)").frame(width: 32)
            }
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textPrimary)
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
    }

    // MARK: Cells

    /// item_gallery_preview.xml; onItemClick opens GalleryActivity at the image. No long press.
    private func previewItem(_ preview: PreviewItem) -> some View {
        Button {
            guard readerLaunch == nil, sourceIsCurrent else { return }
            let handoff = ReaderPreviewHandoff(scope: sourceScope, selectedPosition: preview.position,
                                               batch: model.loadedLaterBatch(containing: preview.position))
            readerLaunch = ReaderLaunch(gid: gid, token: token, pages: galleryPages,
                                        previewSet: initialPreviewSet, previewHandoff: handoff,
                                        position: .page(preview.position))
        } label: {
            GalleryPreviewCell(preview: preview)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-preview-image-\(preview.position + 1)")
    }

    /// getPageData: the preview page of the detail URL (EhUrl.getGalleryDetailUrl(gid, token, page)).
    private static func fetcher(scope: GalleryDetailScope) -> GalleryPreviewsModel.Fetch {
        { page in
            guard scope.session == GalleryActionService.shared.cloudFavoriteContext else {
                throw CancellationError()
            }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.enabled {
                return try await EhOfflineUIFixture.galleryPreviewPage(page)
            }
            #endif
            guard scope.gid > 0, !scope.token.isEmpty else { throw GalleryPreviewsModel.NoGallery() }
            let site = GalleryActionService.siteBaseURL
            let result = try await EhAPI.shared.getPreviewSet(url: "\(site)g/\(scope.gid)/\(scope.token)/?p=\(page)")
            guard scope.session == GalleryActionService.shared.cloudFavoriteContext else {
                throw CancellationError()
            }
            return result
        }
    }
}

/// RefreshLayout.isAlmostBottom for the scroll listener: once the end of the grid is in view,
/// and again for each newly added page.
private struct GalleryPreviewsFooterTrigger: View {
    let page: Int
    let trigger: () -> Void
    @State private var inView = false

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)
            .onGeometryChange(for: Bool.self) { geometry in
                let space: NamedCoordinateSpace = .scrollView(axis: .vertical)
                guard let bounds = geometry.bounds(of: space) else { return false }
                let frame = geometry.frame(in: space)
                return frame.minY < bounds.height + 48 && frame.maxY >= 0
            } action: { value in
                inView = value
            }
            .task(id: inView ? page : nil) {
                if inView { trigger() }
            }
            .accessibilityHidden(true)
    }
}

/// RefreshLayout's footer: pulling up past the end refreshes too (onFooterRefresh), which on
/// the last page reloads it.
private struct GalleryPreviewsFooterPull: ViewModifier {
    let pull: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    > max(geometry.contentSize.height, geometry.containerSize.height)
                        + geometry.contentInsets.bottom + 64
            } action: { _, pulled in
                if pulled { pull() }
            }
        } else {
            content
        }
    }
}

// MARK: - ContentHelper

/// ContentLayout.ContentHelper as GalleryPreviewsHelper uses it: the loaded preview pages from
/// `startPage` up to `endPage`, the page count from the last response, and the view shown.
@MainActor
@Observable
final class GalleryPreviewsModel {
    typealias Fetch = @MainActor (Int) async throws -> (PreviewSet, Int)

    /// error_cannot_find_gallery: getPageData without a gallery.
    struct NoGallery: LocalizedError {
        var errorDescription: String? { "找不到画廊" }
    }

    /// ViewTransition(content, progress, tip).
    enum Shown: Equatable {
        case content, progress, tip(String)
    }

    enum TaskType {
        case refresh, prePage, prePageKeepPos, nextPage, nextPageKeepPos, somewhere, refreshPage
    }

    /// A scroll of the grid to the preview at `position`, at the top.
    struct ScrollRequest: Equatable {
        let position: Int
        let serial: Int
    }

    /// mEmptyString: GalleryPreviewsHelper never sets one.
    static let emptyString = "No hint"

    private(set) var shown: Shown = .progress
    private(set) var previews: [PreviewItem] = []
    private(set) var pages = 0
    private(set) var startPage = 0
    private(set) var endPage = 0
    private(set) var headerRefreshing = false
    private(set) var footerRefreshing = false
    private(set) var scrollRequest: ScrollRequest?
    /// mPageDivider: the end index of each loaded page.
    private(set) var pageDivider: [Int] = []
    private var batches: [Int: PreviewSet] = [:]
    private var taskID = 0
    private var taskType: TaskType = .refresh
    private var taskPage = 0
    private var task: Task<Void, Never>?
    private var hasFirstRefresh = false
    private let fetch: Fetch
    private let toast: @MainActor (String) -> Void

    init(fetch: @escaping Fetch, toast: @escaping @MainActor (String) -> Void = { EhToast.failure($0) }) {
        self.fetch = fetch
        self.toast = toast
    }

    var canGoTo: Bool { shown == .content }

    /// Waits for the page request in flight.
    func settle() async { await task?.value }

    // MARK: Refresh

    /// firstRefresh: the progress view, then the first page; once.
    func firstRefresh() {
        guard !hasFirstRefresh else { return }
        hasFirstRefresh = true
        refresh()
    }

    /// refresh (a tap on the tip): the progress view, then the first page.
    func refresh() {
        shown = .progress
        headerRefreshing = false
        footerRefreshing = false
        start(.refresh, page: 0)
    }

    /// onHeaderRefresh: the page before the first shown one, or the first page again.
    func headerRefresh() async {
        headerRefreshing = true
        footerRefreshing = false
        if startPage > 0 {
            start(.prePageKeepPos, page: startPage - 1)
        } else {
            start(.refresh, page: 0)
        }
        await task?.value
    }

    /// The scroll listener: at the bottom with pages left, the footer refreshes.
    func footerRefreshIfAlmostBottom() {
        guard shown == .content, !headerRefreshing, !footerRefreshing, endPage < pages else { return }
        footerRefresh()
    }

    /// A pull up past the end.
    func footerPull() {
        guard shown == .content, !headerRefreshing, !footerRefreshing else { return }
        footerRefresh()
    }

    /// onFooterRefresh: the next page, or on the last page that page again.
    private func footerRefresh() {
        footerRefreshing = true
        if endPage < pages {
            start(.nextPageKeepPos, page: endPage)
        } else if endPage == pages, endPage > 0 {
            start(.refreshPage, page: endPage - 1)
        } else {
            footerRefreshing = false
        }
    }

    // MARK: Go to

    /// getPageForTop: the page of the preview at the top, -1 without one.
    func page(forTopPosition position: Int?) -> Int {
        guard let position, let index = previews.firstIndex(where: { $0.position == position }) else {
            return -1
        }
        return page(forIndex: index)
    }

    private func page(forIndex index: Int) -> Int {
        guard index >= 0, let slot = pageDivider.firstIndex(where: { index < $0 }) else { return -1 }
        return slot + startPage
    }

    /// goTo: a loaded page scrolls to its start; the page just before or after the loaded ones
    /// is added; any other page replaces them.
    func goTo(_ page: Int) {
        guard page >= 0, page < pages else { return }
        if page >= startPage && page < endPage {
            cancelCurrentTask()
            requestScroll(toIndex: pageStart(page))
        } else if page == startPage - 1 {
            footerRefreshing = false
            headerRefreshing = true
            start(.prePage, page: page)
        } else if page == endPage {
            headerRefreshing = false
            footerRefreshing = true
            start(.nextPage, page: page)
        } else {
            footerRefreshing = false
            headerRefreshing = true
            start(.somewhere, page: page)
        }
    }

    private func pageStart(_ page: Int) -> Int {
        page == startPage ? 0 : pageDivider[page - startPage - 1]
    }

    private func cancelCurrentTask() {
        taskID += 1
        task?.cancel()
        task = nil
        headerRefreshing = false
        footerRefreshing = false
    }

    // MARK: Tasks

    private func start(_ type: TaskType, page: Int) {
        task?.cancel()
        taskID += 1
        let id = taskID
        taskType = type
        taskPage = page
        let fetch = fetch
        task = Task { [weak self] in
            do {
                let (set, pages) = try await fetch(page)
                guard let self, self.taskID == id, !Task.isCancelled else { return }
                self.onGetPageData(set, pages: pages)
            } catch {
                guard let self, self.taskID == id, !Task.isCancelled,
                      !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
                self.onGetException(error)
            }
        }
    }

    /// onGetException: a toast while the grid is shown, else the tip.
    private func onGetException(_ error: Error) {
        headerRefreshing = false
        footerRefreshing = false
        let message = EhError.localizedMessage(for: error)
        let readable = message.isEmpty ? "奇怪的错误" : message
        if shown == .content {
            toast(readable)
        } else {
            shown = .tip(readable)
        }
    }

    private func onGetPageData(_ set: PreviewSet, pages: Int) {
        let data = Self.items(set)
        switch taskType {
        case .refresh: onTypeRefresh(data, set: set, pages: pages, page: 0)
        case .somewhere: onTypeRefresh(data, set: set, pages: pages, page: taskPage)
        case .prePage, .prePageKeepPos: onTypePrePage(data, set: set, pages: pages)
        case .nextPage, .nextPageKeepPos: onTypeNextPage(data, set: set, pages: pages)
        case .refreshPage: onTypeRefreshPage(data, set: set, pages: pages)
        }
    }

    /// onTypeRefresh and onTypeSomeWhere: the page alone, from its top.
    private func onTypeRefresh(_ data: [PreviewItem], set: PreviewSet, pages: Int, page: Int) {
        startPage = page
        endPage = page + 1
        self.pages = pages
        pageDivider = [data.count]
        batches = [page: set]
        previews = data
        finish()
        if !data.isEmpty { requestScroll(toIndex: 0) }
    }

    private func onTypeNextPage(_ data: [PreviewItem], set: PreviewSet, pages: Int) {
        let oldSize = previews.count
        pageDivider.append(oldSize + data.count)
        batches[endPage] = set
        endPage += 1
        self.pages = max(endPage, pages)
        previews += data
        finish()
        // TYPE_NEXT_PAGE (go to) shows the new page from its top; the footer keeps the place.
        if taskType == .nextPage, oldSize < previews.count { requestScroll(toIndex: oldSize) }
    }

    private func onTypePrePage(_ data: [PreviewItem], set: PreviewSet, pages: Int) {
        pageDivider = [data.count] + pageDivider.map { $0 + data.count }
        startPage -= 1
        batches[startPage] = set
        self.pages = max(endPage, pages)
        previews = data + previews
        finish()
        guard !previews.isEmpty else { return }
        // TYPE_PRE_PAGE (go to) shows the new page from its top; a pull keeps the rows in place.
        if taskType == .prePage {
            requestScroll(toIndex: 0)
        } else if !data.isEmpty, data.count < previews.count {
            requestScroll(toIndex: data.count)
        }
    }

    private func onTypeRefreshPage(_ data: [PreviewItem], set: PreviewSet, pages: Int) {
        guard taskPage >= startPage, taskPage < endPage else { return }
        self.pages = max(endPage, pages)
        let slot = taskPage - startPage
        let oldStart = slot == 0 ? 0 : pageDivider[slot - 1]
        let oldEnd = pageDivider[slot]
        previews.replaceSubrange(oldStart..<oldEnd, with: data)
        let newEnd = oldStart + data.count
        for i in slot..<pageDivider.count { pageDivider[i] += newEnd - oldEnd }
        batches[taskPage] = set
        finish()
        if newEnd > oldEnd, newEnd > 0 { requestScroll(toIndex: newEnd - 1) }
    }

    /// The refresh progress stops; the grid, or the empty tip without previews.
    private func finish() {
        headerRefreshing = false
        footerRefreshing = false
        shown = previews.isEmpty ? .tip(Self.emptyString) : .content
    }

    private func requestScroll(toIndex index: Int) {
        guard previews.indices.contains(index) else { return }
        scrollRequest = ScrollRequest(position: previews[index].position, serial: (scrollRequest?.serial ?? 0) + 1)
    }

    /// The loaded later page holding `position`, handed to the reader with the tap.
    func loadedLaterBatch(containing position: Int) -> ReaderPreviewHandoff.Batch? {
        guard let index = previews.firstIndex(where: { $0.position == position }) else { return nil }
        let page = page(forIndex: index)
        guard page > 0, let set = batches[page] else { return nil }
        return .init(index: page, previews: set)
    }

    static func items(_ set: PreviewSet) -> [PreviewItem] {
        switch set {
        case .large(let previews):
            previews.map { PreviewItem(position: $0.position, type: .large(imageUrl: $0.imageUrl)) }
        case .normal(let previews):
            previews.map { PreviewItem(position: $0.position, type: .normal($0)) }
        }
    }
}

// MARK: - 统一预览项模型

struct PreviewItem: Identifiable {
    let id: Int
    let position: Int
    let type: PreviewType
    
    enum PreviewType {
        case large(imageUrl: String)
        case normal(NormalPreview)
    }
    
    init(position: Int, type: PreviewType) {
        self.id = position
        self.position = position
        self.type = type
    }
}

/// Layout only; the thumbnail cache and the reader's original images are unchanged.
struct GalleryPreviewArtwork: View {
    let type: PreviewItem.PreviewType

    var body: some View {
        EhColor.controlHighlight
            .aspectRatio(GalleryPreviewGridSurface.artworkAspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { GalleryPreviewThumbnail(type: type, usesAndroidAspect: true) }
            .clipped()
    }
}

/// Shared image and sprite loading for the gallery and reader page directories.
struct GalleryPreviewThumbnail: View {
    let type: PreviewItem.PreviewType
    var usesAndroidAspect = false

    var body: some View {
        switch type {
        case .large(let imageUrl):
            if usesAndroidAspect {
                CachedAsyncImage(url: URL(string: imageUrl), showProgress: false,
                                 intrinsicContentMode: GalleryPreviewGridSurface.artworkMode) { image in
                    image.resizable()
                } placeholder: {
                    EhColor.controlHighlight
                }
            } else {
                CachedAsyncImage(url: URL(string: imageUrl), showProgress: false) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    EhColor.controlHighlight
                }
            }
        case .normal(let preview):
            SpritePreviewView(preview: preview, usesAndroidAspect: usesAndroidAspect)
        }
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
