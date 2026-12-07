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
    let context: CloudFavoriteContext

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
        hasher.combine(site)
        hasher.combine(fixCoverLink)
        hasher.combine(context.generation)
    }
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
    @State private var resultsSession = GalleryCoverSearchSession()
    @State private var attempt = 0
    @State private var pageAttempt = 0

    private var sessionIsCurrent: Bool {
        route.context == GalleryActionService.shared.cloudFavoriteContext
    }

    var body: some View {
        Group {
            if !sessionIsCurrent {
                ContentUnavailableView("账号或站点已更改", systemImage: "photo.badge.magnifyingglass",
                                       description: Text("返回后重新打开封面搜索。"))
                    .accessibilityIdentifier("cover-search-session-ended")
            } else {
                switch resultsSession.phase {
                case .failed(let message):
                    ContentUnavailableView {
                        Label(message, systemImage: "photo.badge.magnifyingglass")
                    } actions: {
                        Button("重试") { attempt += 1 }
                            .accessibilityIdentifier("cover-search-retry")
                    }
                case .idle, .loading:
                    ProgressView("正在搜索").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded:
                    if resultsSession.galleries.isEmpty {
                        ContentUnavailableView("无匹配画廊", systemImage: "photo")
                    } else {
                        results
                    }
                }
            }
        }
        .navigationTitle("封面搜索")
        #if os(iOS)
        .ehHidesTabBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        .toolbar {
            if EhOfflineUIFixture.coverSearchSessionFixture && resultsSession.appending {
                ToolbarItem(placement: .primaryAction) {
                    Button("切换测试会话") { EhOfflineUIFixture.rotateCoverSearchSession() }
                        .accessibilityIdentifier("cover-search-fixture-switch-session")
                }
            }
        }
        #endif
        .navigationDestination(item: $selectedGallery) { AnyView($0.view()) }
        .task(id: attempt) {
            await resultsSession.loadInitial(site: route.site, isCurrent: { sessionIsCurrent }, fetch: loadFirstPage)
        }
        .task(id: pageAttempt) {
            await resultsSession.loadMore(attempt: pageAttempt, site: route.site,
                                          isCurrent: { sessionIsCurrent }, fetch: loadNextPage)
        }
        .onChange(of: sessionIsCurrent) { _, current in
            guard !current else { return }
            resultsSession.retire()
        }
    }

    private var results: some View {
        ScrollView {
            VStack(spacing: 0) {
                resultCards
                if resultsSession.nextURL != nil {
                    if resultsSession.appendFailed {
                        Text("无法加载下一页")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button(resultsSession.appendFailed ? "重试" : "下一页") {
                        pageAttempt += 1
                    }
                    .disabled(resultsSession.appending)
                    .accessibilityIdentifier("cover-search-next")
                    .padding()
                }
                if resultsSession.appending { ProgressView().padding() }
            }
        }
        .accessibilityIdentifier("cover-search-results")
    }

    @ViewBuilder private var resultCards: some View {
        #if os(iOS)
        if AppSettings.shared.listMode == .grid {
            GalleryWaterfallView(galleries: resultsSession.galleries, thumbnailSize: AppSettings.shared.thumbSize) { gallery, size in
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
            ForEach(resultsSession.galleries) { gallery in
                card(gallery, coverSize: nil)
                Divider()
            }
        }
    }

    private func card(_ gallery: GalleryInfo, coverSize: CGSize?) -> some View {
        Button {
            guard sessionIsCurrent, selectedGallery == nil else { return }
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

    private func loadFirstPage() async throws -> GalleryListResult {
        guard let cached = ThumbnailImageLoader.cachedCoverData(
            url: route.url, site: route.site, fixCoverLink: route.fixCoverLink),
            let image = await Task.detached(priority: .userInitiated, operation: {
                GalleryCoverSearchImage.jpeg(from: cached)
            }).value else { throw GalleryCoverSearchSession.Failure.missingCover }
        // JPEG preparation suspends; never start an upload for a retired route.
        guard !Task.isCancelled, sessionIsCurrent else { throw CancellationError() }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if let fixture = try await EhOfflineUIFixture.coverSearchFirstPage(image: image) { return fixture }
        #endif
        return try await EhAPI.shared.imageSearch(
            imageData: image, filename: "cover.jpg", useSimilarity: true,
            onlyCovers: false, searchExpunged: true, site: route.site)
    }

    private func loadNextPage(_ url: URL) async throws -> GalleryListResult {
        guard !Task.isCancelled, sessionIsCurrent else { throw CancellationError() }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if let fixture = try await EhOfflineUIFixture.coverSearchNextPage(url: url) { return fixture }
        #endif
        return try await EhAPI.shared.getGalleryList(url: url.absoluteString)
    }
}
