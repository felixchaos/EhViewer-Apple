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
    let gid: Int64
    let token: String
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
    @State private var readerTarget: ReaderTarget? = nil
    /// Keep exact image-number jumps distinct from Android's preview-batch picker.
    @State private var showJumpSheet = false
    @State private var jumpText = ""
    
    init(gid: Int64, token: String, totalPages: Int, galleryPages: Int, initialPreviewSet: PreviewSet) {
        self.gid = gid
        self.token = token
        self.totalPages = totalPages
        self.galleryPages = galleryPages
        self.initialPreviewSet = initialPreviewSet
        _vm = State(initialValue: GalleryPreviewsViewModel(seed: initialPreviewSet, totalPages: totalPages))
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
        .navigationTitle("预览 (\(galleryPages)张)")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    batchDraft = vm.batchForPosition(scrollPosition) + 1
                    showBatchPicker = true
                } label: {
                    Image(systemName: "arrow.right.to.line")
                }
                .disabled(totalPages <= 1)
                .accessibilityLabel("跳转预览批次")
                .accessibilityIdentifier("gallery-preview-batch-open")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    jumpText = ""
                    showJumpSheet = true
                } label: {
                    Image(systemName: "number")
                }
                .accessibilityLabel("跳转到图片页码")
                .accessibilityIdentifier("gallery-preview-image-open")
            }
        }
        .sheet(isPresented: $showBatchPicker) {
            NavigationStack {
                Form {
                    Slider(value: Binding(
                        get: { Double(batchDraft) },
                        set: { batchDraft = Int($0) }
                    ), in: 1...Double(max(2, totalPages)), step: 1) {
                        Text("第 \(batchDraft) 批，共 \(totalPages) 批")
                            .accessibilityIdentifier("gallery-preview-batch-draft")
                    }
                    .accessibilityIdentifier("gallery-preview-batch-slider")
                    .accessibilityValue("第 \(batchDraft) 批")
                }
                .navigationTitle("跳转预览批次")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showBatchPicker = false }
                            .accessibilityIdentifier("gallery-preview-batch-cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("跳转") {
                            showBatchPicker = false
                            beginJump(.batch(batchDraft - 1))
                        }
                        .accessibilityIdentifier("gallery-preview-batch-apply")
                    }
                }
            }
            #if os(iOS)
            .presentationDetents([.medium])
            #endif
        }
        .alert("跳转至预览页", isPresented: $showJumpSheet) {
            TextField("1 - \(galleryPages)", text: $jumpText)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("跳转") {
                guard let page = validJumpPage else { return }
                beginJump(.image(page - 1))
            }
            .disabled(validJumpPage == nil)
            Button("取消", role: .cancel) {}
        }
        #if os(iOS)
        .fullScreenCover(item: $readerTarget) { target in
            ImageReaderView(
                gid: gid,
                token: token,
                pages: galleryPages,
                previewSet: initialPreviewSet,
                initialPage: target.page
            )
            .id(gid)
                .presentationBackground(.clear)
        }
        #else
        .sheet(item: $readerTarget) { target in
            ImageReaderView(
                gid: gid,
                token: token,
                pages: galleryPages,
                previewSet: initialPreviewSet,
                initialPage: target.page
            )
            .id(gid)
            .frame(minWidth: 800, minHeight: 600)
        }
        #endif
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
            .background(.regularMaterial)
        }
    }

    private func canRetryJump(_ jump: JumpRequest) -> Bool {
        switch jump.target {
        case .batch: return true
        case .image: return vm.hasNextPage || vm.firstPage > 0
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
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.deepReaderDirectory {
            return try await EhOfflineUIFixture.fetchDirectoryPreviews(batch: page).0
        }
        #endif
        let site = GalleryActionService.siteBaseURL
        let (previews, _) = try await EhAPI.shared.getPreviewSet(url: "\(site)g/\(gid)/\(token)/?p=\(page)")
        return previews
    }

    private func loadNextPage() async {
        do { _ = try await vm.loadNextPage(fetch: fetchPreview) }
        catch { /* The model exposes failure for an explicit retry. */ }
    }

    // MARK: - 预览项 (点击跳转到阅读器，对齐 Android GalleryPreviewsScene.onItemClick)
    
    /// 已读到的页索引（0-based）。与列表行、详情页读同一个键。
    private var readUpTo: Int {
        UserDefaults.standard.integer(forKey: "reading_progress_\(gid)")
    }

    @ViewBuilder
    private func previewItem(preview: PreviewItem) -> some View {
        Button {
            // 对齐 Android: 预览点击直接进入阅读器并定位页面
            readerTarget = ReaderTarget(page: preview.position)
        } label: {
            VStack(spacing: 6) {
                GalleryPreviewArtwork(type: preview.type)
                // 已读的页在底部画一条琥珀线，当前页整格描边。
                // 翻到一半退出来再进预览时，能立刻看出读到哪了。
                .overlay(alignment: .bottom) {
                    if preview.position < readUpTo {
                        Rectangle()
                            .fill(EhColor.accentFill)
                            .frame(height: 2)
                    }
                }
                .overlay {
                    if preview.position == readUpTo {
                        RoundedRectangle(cornerRadius: EhRadius.thumbnail, style: .continuous)
                            .strokeBorder(EhColor.accentFill, lineWidth: 1.5)
                    }
                }

                // 页码标签 (1-based，对齐 Android preview.getPosition() + 1)
                Text("\(preview.position + 1)")
                    .font(EhFont.mono(11))
                    .foregroundStyle(
                        preview.position == readUpTo ? EhColor.accent : EhColor.tertiaryLabel
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-preview-image-\(preview.position + 1)")
    }
}

    private struct ReaderTarget: Identifiable {
        let id = UUID()
        let page: Int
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
        EhColor.thumbnailPlaceholder
            .aspectRatio(GalleryPreviewGridSurface.artworkAspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { GalleryPreviewThumbnail(type: type, usesAndroidAspect: true) }
            .clipShape(.rect(cornerRadius: EhRadius.thumbnail))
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
                    EhColor.thumbnailPlaceholder
                }
            } else {
                CachedAsyncImage(url: URL(string: imageUrl), showProgress: false) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    EhColor.thumbnailPlaceholder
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
    private var batches: [Int: PreviewSet] = [:]
    private var batchByPosition: [Int: Int] = [:]
    private var request: (id: UUID, page: Int, action: LoadAction, task: Task<Bool, Error>)?

    private enum LoadAction { case append, prepend, replace }

    var hasNextPage: Bool { nextPage < totalPages }

    init(seed: PreviewSet, totalPages: Int) {
        self.totalPages = totalPages
        batches[0] = seed
        appendPreviews(from: seed, batch: 0)
    }

    func batchForPosition(_ position: Int?) -> Int {
        position.flatMap { batchByPosition[$0] } ?? firstPage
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

    private func loadBatch(_ page: Int, action: LoadAction, fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
        try Task.checkCancellation()
        if let request {
            guard request.page == page, request.action == action else { return false }
            return try await request.task.value
        }

        let id = UUID()
        isLoadingMore = true
        pageFailed = false
        let task = Task {
            defer {
                if request?.id == id {
                    request = nil
                    isLoadingMore = false
                }
            }
            do {
                let previews: PreviewSet
                if let cached = batches[page] { previews = cached }
                else { previews = try await fetch(page) }
                try Task.checkCancellation()
                guard request?.id == id else { throw CancellationError() }
                if action == .replace {
                    switch previews {
                    case .large(let items) where items.isEmpty: return false
                    case .normal(let items) where items.isEmpty: return false
                    default: break
                    }
                }
                batches[page] = previews
                switch action {
                case .append:
                    nextPage = page + 1
                case .prepend:
                    firstPage = page
                case .replace:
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
        request = (id, page, action, task)
        return try await task.value
    }

    func cancelPageRequest() {
        request?.task.cancel()
        request = nil
        isLoadingMore = false
    }

    func loadUpTo(position: Int, fetch: @escaping @MainActor (Int) async throws -> PreviewSet) async throws -> Bool {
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
