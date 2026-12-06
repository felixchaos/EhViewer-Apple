import EhAPI
import EhDownload
import EhModels
import EhSpider
import ImageIO
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Page positions remain selectable even when the preview source is unavailable.
struct ReaderPageGrid: View {
    let total: Int
    let current: Int
    let localDirectory: URL?
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var visiblePage: Int?
    @State private var previews: ReaderPreviewSource
    @State private var localThumbnails = ReaderLocalThumbnailCache()

    init(total: Int, current: Int, gid: Int64, token: String,
         seed: PreviewSet?, localDirectory: URL?, onSelect: @escaping (Int) -> Void) {
        self.total = total
        self.current = current
        _visiblePage = State(initialValue: (0..<max(total, 0)).contains(current) ? current : nil)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        self.localDirectory = EhOfflineUIFixture.deepReaderDirectory ? nil : localDirectory
        #else
        self.localDirectory = localDirectory
        #endif
        self.onSelect = onSelect
        let cached = GalleryCache.shared.getDetail(gid: gid).flatMap { $0.info.token == token ? $0 : nil }
        let site = GalleryActionService.siteBaseURL
        var fetch: ReaderPreviewSource.Fetch?
        if OfflineGallery.isImported(gid: gid, token: token) {
            fetch = nil
        } else {
            fetch = { page in
                try await EhAPI.shared.getPreviewSet(url: "\(site)g/\(gid)/\(token)/?p=\(page)")
            }
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.deepReaderDirectory {
            fetch = { try await EhOfflineUIFixture.fetchDirectoryPreviews(batch: $0) }
        }
        #endif
        _previews = State(initialValue: ReaderPreviewSource(
            seed: seed ?? cached?.previewSet, batchCount: cached?.previewPages, fetch: fetch
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 136), spacing: 10)], spacing: 12) {
                    ForEach(0..<max(total, 0), id: \.self) { index in
                        ReaderPageGridCell(index: index, selected: index == current,
                                           directory: localDirectory, previews: previews,
                                           localThumbnails: localThumbnails) {
                            onSelect(index)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(EhSpacing.page)
            }
            // Bind the initial target to layout rather than issuing a scroll command
            // before the sheet has measured its adaptive grid.
            .scrollPosition(id: $visiblePage, anchor: .center)
            .background(EhColor.background)
            .navigationTitle("跳转到第 \(current + 1) 页")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onDisappear { previews.cancel() }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }
}

private struct ReaderPageGridCell: View {
    let index: Int
    let selected: Bool
    let directory: URL?
    let previews: ReaderPreviewSource
    let localThumbnails: ReaderLocalThumbnailCache
    let select: () -> Void

    @State private var localImage: PlatformImage?
    @State private var galleryImage: PreviewItem.PreviewType?

    private var thumbnailAccessibilityValue: String {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.deepReaderDirectory {
            return galleryImage == nil ? "等待缩略图" : "目录预览已定位"
        }
        #endif
        return localImage == nil ? "" : "本地缩略图"
    }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 4) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .background(EhColor.thumbnailPlaceholder)
                    .overlay {
                        if let localImage {
                            #if os(iOS)
                            Image(uiImage: localImage).resizable().aspectRatio(contentMode: .fill)
                            #else
                            Image(nsImage: localImage).resizable().aspectRatio(contentMode: .fill)
                            #endif
                        } else if let galleryImage {
                            GalleryPreviewThumbnail(type: galleryImage)
                        } else {
                            Image(systemName: "photo")
                                .foregroundStyle(EhColor.tertiaryLabel)
                        }
                    }
                    .clipShape(.rect(cornerRadius: EhRadius.thumbnail))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: EhRadius.thumbnail)
                                .strokeBorder(EhColor.accentFill, lineWidth: 2)
                        }
                    }
                Text("\(index + 1)")
                    .font(EhFont.mono(13, weight: selected ? .bold : .regular))
                    .foregroundStyle(selected ? EhColor.accent : EhColor.label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(index + 1)")
        .accessibilityIdentifier("reader-directory-page-\(index + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(thumbnailAccessibilityValue)
        .task {
            if localImage != nil || galleryImage != nil { return }
            if let directory,
               let image = await localThumbnails.image(in: directory, for: index),
               !Task.isCancelled {
                localImage = image
                return
            }
            guard !Task.isCancelled else { return }
            let image = await previews.preview(for: index)
            if !Task.isCancelled { galleryImage = image }
        }
    }
}

/// A shared request for each server batch. A deep jump asks only for its batch,
/// not every intervening preview page. Unavailable previews do not disable jumps.
@MainActor
final class ReaderPreviewSource {
    typealias Fetch = @MainActor (Int) async throws -> (PreviewSet, Int)

    private struct Pending {
        let id: UUID
        let task: Task<(PreviewSet, Int)?, Never>
    }

    private var items: [Int: PreviewItem.PreviewType] = [:]
    private var batchSize: Int?
    private var batchCount: Int?
    private var completed: Set<Int> = []
    private var requests: [Int: Pending] = [:]
    private let fetch: Fetch?

    init(seed: PreviewSet?, batchCount: Int?, fetch: Fetch?) {
        self.batchCount = batchCount
        self.fetch = fetch
        if let seed {
            merge(seed, firstBatch: true)
            // Need the server count for later batches, even if this seed is complete.
            if batchSize != nil, batchCount != nil { completed.insert(0) }
        }
    }

    func preview(for index: Int) async -> PreviewItem.PreviewType? {
        guard index >= 0, !Task.isCancelled else { return nil }
        if let item = items[index] { return item }
        if batchSize == nil || batchCount == nil { await load(0) }
        if let item = items[index] { return item }
        guard !Task.isCancelled, let batchSize, let batchCount else { return nil }
        let batch = index / batchSize
        guard batch < batchCount else { return nil }
        await load(batch)
        return items[index]
    }

    func cancel() {
        requests.values.forEach { $0.task.cancel() }
        requests.removeAll()
    }

    private func load(_ batch: Int) async {
        guard !completed.contains(batch), let fetch, !Task.isCancelled else { return }
        let pending: Pending
        if let running = requests[batch] {
            pending = running
        } else {
            let task = Task { try? await fetch(batch) }
            pending = Pending(id: UUID(), task: task)
            requests[batch] = pending
        }

        let result = await pending.task.value
        guard requests[batch]?.id == pending.id else { return }
        requests[batch] = nil
        // Prevent repeated requests from every visible cell if this batch fails.
        // Reopening the directory creates a new source and permits retry.
        completed.insert(batch)
        if let (previews, count) = result {
            if batch == 0 { batchCount = count }
            merge(previews, firstBatch: batch == 0)
        }
    }

    private func merge(_ set: PreviewSet, firstBatch: Bool) {
        let positions: [Int]
        switch set {
        case .large(let pages):
            positions = pages.map(\.position)
            for page in pages { items[page.position] = .large(imageUrl: page.imageUrl) }
        case .normal(let pages):
            positions = pages.map(\.position)
            for page in pages { items[page.position] = .normal(page) }
        }
        if firstBatch, !positions.isEmpty, Set(positions) == Set(0..<positions.count) {
            batchSize = positions.count
        }
    }
}

/// Decode only the small preview from the file, with one decode at a time.
/// This cache does not hold original reader bitmaps or use the reader download queue.
private actor ReaderLocalThumbnailCache {
    private let images = NSCache<NSURL, PlatformImage>()

    init() {
        images.countLimit = 96
        images.totalCostLimit = 24 * 1024 * 1024
    }

    func image(in directory: URL, for index: Int) -> PlatformImage? {
        guard !Task.isCancelled,
              let url = SpiderInfoFile.getLocalImageURL(in: directory, pageIndex: index) else { return nil }
        if let cached = images.object(forKey: url as NSURL) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 320,
              ] as CFDictionary), !Task.isCancelled else { return nil }
        #if os(iOS)
        let image = UIImage(cgImage: thumbnail)
        #else
        let image = NSImage(cgImage: thumbnail, size: .zero)
        #endif
        images.setObject(image, forKey: url as NSURL, cost: thumbnail.bytesPerRow * thumbnail.height)
        return image
    }
}
