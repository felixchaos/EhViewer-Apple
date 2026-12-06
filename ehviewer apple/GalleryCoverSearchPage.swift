import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import EhModels
import EhAPI
import EhSettings

struct GalleryCoverSearchRoute: Hashable {
    let url: URL
    let site: EhSite
    let fixCoverLink: Bool
}

private enum GalleryCoverSearchImage {
    /// Decode and orient only a thumbnail. Re-encoding strips source metadata.
    nonisolated static func jpeg(from data: Data) -> Data? {
        guard data.count <= 12 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.88
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

struct GalleryCoverSearchPage: View {
    let route: GalleryCoverSearchRoute
    let destination: (GalleryInfo) -> WorkspaceGalleryDestination
    @State private var selectedGallery: WorkspaceGalleryDestination?
    @State private var galleries: [GalleryInfo] = []
    @State private var started = false
    @State private var loading = false
    @State private var startError: String?
    @State private var attempt = 0
    @State private var nextURL: URL?
    @State private var visitedPages: Set<URL> = []
    @State private var pageAttempt = 0
    @State private var handledPageAttempt = 0
    @State private var appending = false
    @State private var appendFailed = false

    var body: some View {
        Group {
            if let startError {
                ContentUnavailableView {
                    Label(startError, systemImage: "photo.badge.magnifyingglass")
                } actions: {
                    Button("重试") { attempt += 1 }
                        .accessibilityIdentifier("cover-search-retry")
                }
            } else if loading || !started {
                ProgressView("正在搜索").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if galleries.isEmpty {
                ContentUnavailableView("无匹配画廊", systemImage: "photo")
            } else {
                results
            }
        }
        .navigationTitle("封面搜索")
        #if os(iOS)
        .ehHidesTabBar()
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .navigationDestination(item: $selectedGallery) { AnyView($0.view()) }
        .task(id: attempt) { await loadInitial() }
        .task(id: pageAttempt) {
            guard pageAttempt != handledPageAttempt else { return }
            handledPageAttempt = pageAttempt
            await loadMore()
        }
    }

    private var results: some View {
        ScrollView {
            VStack(spacing: 0) {
                resultCards
                if nextURL != nil {
                    if appendFailed {
                        Text("无法加载下一页")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button(appendFailed ? "重试" : "下一页") {
                        appendFailed = false
                        pageAttempt += 1
                    }
                    .disabled(appending)
                    .accessibilityIdentifier("cover-search-next")
                    .padding()
                }
                if appending { ProgressView().padding() }
            }
        }
        .accessibilityIdentifier("cover-search-results")
    }

    @ViewBuilder private var resultCards: some View {
        #if os(iOS)
        if AppSettings.shared.listMode == .grid {
            GalleryWaterfallView(galleries: galleries, thumbnailSize: AppSettings.shared.thumbSize) { gallery, size in
                card(gallery, coverSize: size)
            }
        } else {
            listCards
        }
        #else
        listCards
        #endif
    }

    private var listCards: some View {
        LazyVStack(spacing: 0) {
            ForEach(galleries) { gallery in
                card(gallery, coverSize: nil)
                Divider()
            }
        }
    }

    private func card(_ gallery: GalleryInfo, coverSize: CGSize?) -> some View {
        Button {
            selectedGallery = destination(gallery)
        } label: {
            GalleryRow(gallery: gallery, showJpnTitle: AppSettings.shared.showJpnTitle,
                       showsContextMenu: false, presentation: AppSettings.shared.listMode,
                       waterfallCoverSize: coverSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle))
        .accessibilityIdentifier("cover-search-result-\(gallery.gid)")
    }

    private func loadInitial() async {
        guard !started, !loading else { return }
        loading = true
        defer { loading = false }
        startError = nil
        guard AppSettings.shared.gallerySite == route.site,
              let cached = ThumbnailImageLoader.cachedCoverData(url: route.url, site: route.site, fixCoverLink: route.fixCoverLink),
              let image = await Task.detached(priority: .userInitiated, operation: {
                  GalleryCoverSearchImage.jpeg(from: cached)
              }).value else {
            if !Task.isCancelled { startError = "封面缓存不可用" }
            return
        }
        guard !Task.isCancelled, AppSettings.shared.gallerySite == route.site else { return }
        do {
            let result: GalleryListResult
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = try await EhOfflineUIFixture.coverSearchFirstPage(image: image) {
                result = fixture
            } else {
                result = try await requestCoverSearch(image)
            }
            #else
            result = try await requestCoverSearch(image)
            #endif
            guard !Task.isCancelled, AppSettings.shared.gallerySite == route.site else { return }
            apply(result)
            started = true
        } catch {
            if !Task.isCancelled { startError = "封面搜索失败" }
        }
    }

    private func requestCoverSearch(_ image: Data) async throws -> GalleryListResult {
        try await EhAPI.shared.imageSearch(imageData: image, filename: "cover.jpg", useSimilarity: true,
                                          onlyCovers: false, searchExpunged: true, site: route.site)
    }

    private func loadMore() async {
        guard !appending, let url = nextURL, !visitedPages.contains(url),
              AppSettings.shared.gallerySite == route.site else { return }
        appending = true
        defer { appending = false }
        do {
            let result: GalleryListResult
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = try await EhOfflineUIFixture.coverSearchNextPage(url: url) {
                result = fixture
            } else {
                result = try await EhAPI.shared.getGalleryList(url: url.absoluteString)
            }
            #else
            result = try await EhAPI.shared.getGalleryList(url: url.absoluteString)
            #endif
            guard !Task.isCancelled, AppSettings.shared.gallerySite == route.site else { return }
            visitedPages.insert(url)
            apply(result)
        } catch {
            if !Task.isCancelled { appendFailed = true }
        }
    }

    private func apply(_ result: GalleryListResult) {
        var gids = Set(galleries.map(\.gid))
        let added = result.galleries.filter { $0.gid > 0 && gids.insert($0.gid).inserted }
        galleries.append(contentsOf: added)
        nextURL = added.isEmpty || result.nextPage == 0 ? nil : result.nextHref
            .flatMap { EhURL.imageSearchNavigationURL($0, site: route.site) }
            .flatMap { visitedPages.contains($0) ? nil : $0 }
    }
}
