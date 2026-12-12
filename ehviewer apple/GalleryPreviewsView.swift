//
//  GalleryPreviewsView.swift
//  ehviewer apple
//
//  预览图懒加载查看 (对齐 Android GalleryPreviewsScene - 滚动加载全部预览)
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings

struct GalleryPreviewsView: View {
    @State private var sourceScope: GalleryDetailScope
    private var gid: Int64 { sourceScope.gid }
    private var token: String { sourceScope.token }
    private var sourceIsCurrent: Bool {
        sourceScope.session == GalleryActionService.shared.cloudFavoriteContext
    }
    let totalPages: Int
    let galleryPages: Int
    let initialPreviewSet: PreviewSet
    
    @State private var vm: GalleryPreviewsViewModel
    @State private var scrollPosition: Int?
    @State private var jumpRequest: JumpRequest?
    @State private var jumpFailed = false
    @State private var retryPage: UUID?
    @State private var previousPageRequest: UUID?
    @State private var showBatchPicker = false
    @State private var batchDraft = 1

    private struct JumpRequest: Equatable {
        enum Target: Equatable { case image(Int), batch(Int) }
        let target: Target
        let id = UUID()

        var label: String {
            switch target {
            case .image(let position): return "第 \(position + 1) 页"
            case .batch(let index): return "第 \(index + 1) 批"
            }
        }
    }
    @State private var readerLaunch: ReaderLaunch?
    /// Keep exact image-number jumps distinct from Android's preview-batch picker.
    @State private var showJumpSheet = false
    @State private var jumpText = ""
    
    init(scope: GalleryDetailScope, totalPages: Int, galleryPages: Int, initialPreviewSet: PreviewSet) {
        _sourceScope = State(initialValue: scope)
        self.totalPages = totalPages
        self.galleryPages = galleryPages
        self.initialPreviewSet = initialPreviewSet
        _vm = State(initialValue: GalleryPreviewsViewModel(seed: initialPreviewSet, totalPages: totalPages,
                                                           galleryPages: galleryPages))
    }
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if vm.firstPage > 0 {
                    Button("加载上一批") { previousPageRequest = UUID() }
                        .disabled(vm.isLoadingMore || jumpRequest != nil)
                        .padding(.top, 12)
                        .accessibilityIdentifier("gallery-preview-previous")
                }
                GalleryPreviewTileGrid(surface: .full) {
                    ForEach(vm.allPreviews, id: \.position) { preview in
                        previewItem(preview: preview)
                    }
                }
                .padding(.vertical, 4)

                previewFooter
            }
        }
        .scrollPosition(id: $scrollPosition, anchor: .top)
        // Keep the viewport unchanged on failure or cancellation.
        .overlay(alignment: .bottom) { jumpStatus }
        .task(id: retryPage) {
            if retryPage != nil { await loadNextPage() }
        }
        .task(id: previousPageRequest) {
            guard previousPageRequest != nil, jumpRequest == nil else { return }
            let anchor = scrollPosition
            do {
                if try await vm.loadPreviousPage(fetch: fetchPreview), let anchor, !Task.isCancelled {
                    scrollPosition = anchor
                }
            } catch {
                if !Task.isCancelled { EhToast.failure("上一批预览加载失败。") }
            }
        }
        .task(id: jumpRequest) {
            guard let request = jumpRequest else { return }
            do {
                let destination: Int?
                switch request.target {
                case .image(let position):
                    destination = try await vm.loadUpTo(position: position, fetch: fetchPreview) ? position : nil
                case .batch(let page):
                    destination = try await vm.jumpToBatch(page, fetch: fetchPreview)
                }
                guard !Task.isCancelled, request == jumpRequest else { return }
                if let destination {
                    jumpRequest = nil
                    withAnimation { scrollPosition = destination }
                } else {
                    jumpFailed = true
                }
            } catch {
                guard !Task.isCancelled, request == jumpRequest else { return }
                jumpFailed = true
            }
        }
        .onDisappear {
            jumpRequest = nil
            jumpFailed = false
            retryPage = nil
            previousPageRequest = nil
            vm.cancelPageRequest()
        }
        // GalleryPreviewsScene: Toolbar 画廊预览 with the 跳页 action (v_go_to_dark_x24).
        .ehPushedPageHeader("画廊预览") {
            Button {
                batchDraft = vm.batchForPosition(scrollPosition) + 1
                showBatchPicker = true
            } label: {
                EhDrawableIcon("v_go_to_dark_x24")
            }
            .disabled(totalPages <= 1)
            .accessibilityLabel("跳页")
            .accessibilityIdentifier("gallery-preview-batch-open")
            // An iOS addition: jump to an exact image number, not only to a preview page.
            Button {
                jumpText = ""
                showJumpSheet = true
            } label: {
                Image(systemName: "number")
            }
            .accessibilityLabel("跳转到图片页码")
            .accessibilityIdentifier("gallery-preview-image-open")
        }
        .ehWindowOverlay(isPresented: showBatchPicker) { goToDialog }
        .ehWindowOverlay(isPresented: showJumpSheet) { imageJumpDialog }
        .ehReaderModal($readerLaunch)
    }
    
    /// dialog_go_to.xml in an AlertDialog titled 跳页: 1, a slider over the preview pages and
    /// their count; OK only, a tap outside cancels.
    private var goToDialog: some View {
        EhAlertDialog(title: "跳页", identifier: "gallery-preview-go-to",
                      buttons: [EhDialogButton("确定", identifier: "gallery-preview-batch-apply") {
                          showBatchPicker = false
                          beginJump(.batch(batchDraft - 1))
                      }],
                      onCancel: { showBatchPicker = false }) {
            HStack(spacing: 0) {
                Text(verbatim: "1").frame(width: 32)
                Slider(value: Binding(get: { Double(batchDraft) }, set: { batchDraft = Int($0.rounded()) }),
                       in: 1...Double(max(2, totalPages)), step: 1)
                    .tint(EhColor.accent)
                    .frame(height: 48)
                    .accessibilityIdentifier("gallery-preview-batch-slider")
                    .accessibilityValue("第 \(batchDraft) 批")
                Text(verbatim: "\(totalPages)").frame(width: 32)
            }
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textPrimary)
            .padding(.horizontal, 16)
        }
    }

    /// The iOS image-number jump, in the same AlertDialog family as 跳页.
    private var imageJumpDialog: some View {
        #if os(iOS)
        EhTextFieldDialog(title: "跳转至预览页", text: $jumpText, hint: "1 - \(galleryPages)",
                          keyboard: .numberPad, identifier: "gallery-preview-image-dialog",
                          fieldIdentifier: "gallery-preview-image-field", buttons: imageJumpButtons,
                          onCancel: { showJumpSheet = false })
        #else
        EhTextFieldDialog(title: "跳转至预览页", text: $jumpText, hint: "1 - \(galleryPages)",
                          identifier: "gallery-preview-image-dialog",
                          fieldIdentifier: "gallery-preview-image-field", buttons: imageJumpButtons,
                          onCancel: { showJumpSheet = false })
        #endif
    }

    private var imageJumpButtons: [EhDialogButton] {
        [
            EhDialogButton("取消", identifier: "gallery-preview-image-cancel") { showJumpSheet = false },
            EhDialogButton("跳转", identifier: "gallery-preview-image-jump", isEnabled: validJumpPage != nil) {
                guard let page = validJumpPage else { return }
                showJumpSheet = false
                beginJump(.image(page - 1))
            },
        ]
    }

    @ViewBuilder
    private var previewFooter: some View {
        if vm.pageFailed {
            VStack(spacing: 8) {
                Text("预览加载失败。")
                Button("重试") { retryPage = UUID() }
                    .disabled(jumpRequest != nil)
            }
            .padding()
        } else if vm.isLoadingMore {
            ProgressView().padding()
        } else if vm.hasNextPage && !vm.allPreviews.isEmpty {
            Color.clear.frame(height: 1)
                .task(id: jumpRequest == nil ? vm.nextPage : nil) {
                    guard jumpRequest == nil else { return }
                    await loadNextPage()
                }
        }
    }

    @ViewBuilder
    private var jumpStatus: some View {
        if let jump = jumpRequest {
            HStack {
                if jumpFailed {
                    Text("\(jump.label)预览不可用。")
                } else {
                    ProgressView("正在加载\(jump.label)")
                }
                Spacer()
                if jumpFailed && canRetryJump(jump) {
                    Button("重试") { beginJump(jump.target) }
                }
                Button(jumpFailed ? "关闭" : "取消") { cancelJump() }
                    .accessibilityIdentifier("gallery-preview-jump-dismiss")
            }
            .padding()
            .background(EhColor.card)
        }
    }

    private func canRetryJump(_ jump: JumpRequest) -> Bool {
        switch jump.target {
        case .batch: return true
        case .image(let position): return vm.canRetryImageJump(to: position)
        }
    }

    private var validJumpPage: Int? {
        guard let page = Int(jumpText), page >= 1, page <= galleryPages else { return nil }
        return page
    }

    private func beginJump(_ target: JumpRequest.Target) {
        if jumpRequest != nil { vm.cancelPageRequest() }
        previousPageRequest = nil
        jumpFailed = false
        jumpRequest = JumpRequest(target: target)
    }

    private func cancelJump() {
        if !jumpFailed { vm.cancelPageRequest() }
        jumpRequest = nil
        jumpFailed = false
    }

    private func fetchPreview(_ page: Int) async throws -> PreviewSet {
        guard sourceIsCurrent else { throw CancellationError() }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.deepReaderDirectory {
            return try await EhOfflineUIFixture.fetchFullGridPreviews(batch: page)
        }
        #endif
        let site = GalleryActionService.siteBaseURL
        let (previews, _) = try await EhAPI.shared.getPreviewSet(url: "\(site)g/\(gid)/\(token)/?p=\(page)")
        guard sourceIsCurrent else { throw CancellationError() }
        return previews
    }

    private func loadNextPage() async {
        do { _ = try await vm.loadNextPage(fetch: fetchPreview) }
        catch { /* The model exposes failure for an explicit retry. */ }
    }

    // MARK: - 预览项 (点击跳转到阅读器，对齐 Android GalleryPreviewsScene.onItemClick)

    @ViewBuilder
    private func previewItem(preview: PreviewItem) -> some View {
        Button {
            // 对齐 Android: 预览点击直接进入阅读器并定位页面
            guard readerLaunch == nil, sourceIsCurrent else { return }
            let handoff = ReaderPreviewHandoff(scope: sourceScope, selectedPosition: preview.position,
                                               batch: vm.loadedLaterBatch(containing: preview.position))
            readerLaunch = ReaderLaunch(gid: gid, token: token, pages: galleryPages,
                                        previewSet: initialPreviewSet, previewHandoff: handoff,
                                        position: .page(preview.position))
        } label: {
            GalleryPreviewCell(preview: preview)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-preview-image-\(preview.position + 1)")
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

// MARK: - ViewModel

@MainActor
@Observable
final class GalleryPreviewsViewModel {
    private(set) var allPreviews: [PreviewItem] = []
    private(set) var firstPage = 0
    private(set) var nextPage = 1
    private(set) var isLoadingMore = false
    private(set) var pageFailed = false
    private var positions: Set<Int> = []
    private let totalPages: Int
    private let galleryPages: Int?
    private let layout: PreviewBatchLayout?
    private var batches: [Int: PreviewSet] = [:]
    private var batchByPosition: [Int: Int] = [:]
    private var request: BatchRequest?

    private enum LoadAction { case append, prepend, replace, merge }

    private struct BatchRequest {
        let id: UUID
        let page: Int
        let action: LoadAction
        var requiredPosition: Int?
        let task: Task<Bool, Error>
    }

    var hasNextPage: Bool { nextPage < totalPages }

    init(seed: PreviewSet, totalPages: Int, galleryPages: Int? = nil) {
        self.totalPages = totalPages
        self.galleryPages = galleryPages
        let firstPositions = (0..<seed.count).compactMap { seed.position(at: $0) }
        if let galleryPages, galleryPages > 0, totalPages > 0,
           let candidate = PreviewBatchLayout(firstBatch: firstPositions),
           candidate.width <= galleryPages,
           candidate.batch(containing: galleryPages - 1) == totalPages - 1 {
            layout = candidate
        } else {
            layout = nil
        }
        batches[0] = seed
        appendPreviews(from: seed, batch: 0)
    }

    func batchForPosition(_ position: Int?) -> Int {
        position.flatMap { batchByPosition[$0] } ?? firstPage
    }

    func loadedLaterBatch(containing position: Int) -> ReaderPreviewHandoff.Batch? {
        guard let index = batchByPosition[position], index > 0, let previews = batches[index] else { return nil }
        return .init(index: index, previews: previews)
    }

    // The grid sentinel and exact-image jump share the same incremental request.
    func loadNextPage(fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
        guard hasNextPage else { return false }
        return try await loadBatch(nextPage, action: .append, fetch: fetch)
    }

    func loadPreviousPage(fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
        guard firstPage > 0 else { return false }
        if request != nil { cancelPageRequest() }
        return try await loadBatch(firstPage - 1, action: .prepend, fetch: fetch)
    }

    func jumpToBatch(_ page: Int, fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Int? {
        guard (0..<totalPages).contains(page) else { return nil }
        cancelPageRequest()
        if (firstPage..<nextPage).contains(page), let position = firstPosition(in: page) { return position }
        guard try await loadBatch(page, action: .replace, fetch: fetch) else { return nil }
        return firstPosition(in: page)
    }

    private func firstPosition(in page: Int) -> Int? {
        allPreviews.first { batchByPosition[$0.position] == page }?.position
    }

    private func loadBatch(_ page: Int, action: LoadAction, requiredPosition: Int? = nil,
                           fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
        try Task.checkCancellation()
        if let active = request {
            guard active.page == page, active.action == action else { return false }
            // An exact jump can join the grid's existing append/prepend. Promote
            // the validation before that response can change the visible rows.
            if let requiredPosition { request?.requiredPosition = requiredPosition }
            return try await active.task.value
        }

        let id = UUID()
        isLoadingMore = true
        if action == .append { pageFailed = false }
        let task = Task {
            defer {
                if request?.id == id {
                    request = nil
                    isLoadingMore = false
                }
            }
            do {
                let previews: PreviewSet
                if let cached = batches[page],
                   Self.contains(request?.requiredPosition, in: cached) {
                    previews = cached
                } else {
                    previews = try await fetch(page)
                }
                try Task.checkCancellation()
                guard let active = request, active.id == id else { throw CancellationError() }
                guard Self.contains(active.requiredPosition, in: previews),
                      action != .replace || !previews.isEmpty else { return false }
                batches[page] = previews
                switch action {
                case .append:
                    nextPage = page + 1
                case .prepend:
                    firstPage = page
                case .merge: break  // Fill a hole in a visible batch without resetting the grid.
                case .replace:
                    pageFailed = false
                    positions.removeAll()
                    batchByPosition.removeAll()
                    allPreviews.removeAll()
                    firstPage = page
                    nextPage = page + 1
                }
                appendPreviews(from: previews, batch: page)
                return true
            } catch {
                if request?.id == id, !Task.isCancelled, !(error is CancellationError) {
                    pageFailed = action == .append
                }
                throw error
            }
        }
        request = BatchRequest(id: id, page: page, action: action,
                               requiredPosition: requiredPosition, task: task)
        return try await task.value
    }

    private static func contains(_ position: Int?, in previews: PreviewSet) -> Bool {
        guard let position else { return true }
        return (0..<previews.count).contains { previews.position(at: $0) == position }
    }

    func cancelPageRequest() {
        request?.task.cancel()
        request = nil
        isLoadingMore = false
    }

    private func exactBatch(for position: Int) -> Int? {
        guard let galleryPages, position >= 0, position < galleryPages else { return nil }
        return layout?.batch(containing: position)
    }

    func canRetryImageJump(to position: Int) -> Bool {
        exactBatch(for: position) != nil || hasNextPage || firstPage > 0
    }

    func loadUpTo(position: Int, fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
        try Task.checkCancellation()
        guard position >= 0, galleryPages.map({ position < $0 }) != false else { return false }
        if positions.contains(position) { return true }

        if let page = exactBatch(for: position) {
            let action: LoadAction
            if page == nextPage { action = .append }
            else if page == firstPage - 1 { action = .prepend }
            else if (firstPage..<nextPage).contains(page) { action = .merge }
            else { action = .replace }

            if let active = request,
               active.page != page || active.action != action
                   || active.requiredPosition.map({ $0 != position }) == true {
                cancelPageRequest()
            }
            let accepted = try await loadBatch(page, action: action, requiredPosition: position, fetch: fetch)
            try Task.checkCancellation()
            return accepted && positions.contains(position)
        }

        // Without trustworthy first-batch geometry, preserve the existing scan.
        while !positions.contains(position) {
            try Task.checkCancellation()
            if firstPage > 0, let first = allPreviews.first?.position, position < first {
                guard try await loadPreviousPage(fetch: fetch) else { return false }
            } else {
                guard try await loadNextPage(fetch: fetch) else { return false }
            }
        }
        try Task.checkCancellation()
        return true
    }

    private func appendPreviews(from previewSet: PreviewSet, batch: Int) {
        let items: [PreviewItem]
        switch previewSet {
        case .large(let previews):
            items = previews.map { PreviewItem(position: $0.position, type: .large(imageUrl: $0.imageUrl)) }
        case .normal(let previews):
            items = previews.map { PreviewItem(position: $0.position, type: .normal($0)) }
        }
        let newItems = items.filter { positions.insert($0.position).inserted }
        for item in newItems { batchByPosition[item.position] = batch }
        if !newItems.isEmpty {
            allPreviews = (allPreviews + newItems).sorted { $0.position < $1.position }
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
