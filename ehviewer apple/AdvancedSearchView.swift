//
//  AdvancedSearchView.swift
//  ehviewer apple
//
//  The search panel's state (SearchLayout), and the query suggestion rows and gallery
//  links the SearchBar offers while typing.
//

import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import EhModels
import EhSettings
import EhParser
import EhAPI

// MARK: - 搜索模式

enum SearchMode: Int, CaseIterable {
    case normal = 0
    case subscription = 1
    case uploader = 2
    case tag = 3

    var label: String {
        switch self {
        case .normal:       return "Normal search"
        case .subscription: return "Subscription search"
        case .uploader:     return "Specify uploader"
        case .tag:          return "Specify tag"
        }
    }

    var listMode: Int {
        switch self {
        case .normal:       return 0
        case .subscription: return 5
        case .uploader:     return 1
        case .tag:          return 2
        }
    }
}

// MARK: - AdvancedSearchState

struct AdvancedSearchState {
    var searchMode: SearchMode = .normal
    var selectedCategories: Int = EhCategory.all.rawValue
    var enableAdvance = false

    var searchGalleryName = true
    var searchGalleryTags = true
    var searchGalleryDescription = false
    var searchTorrentFilenames = false
    var onlyShowWithTorrents = false
    var searchLowPowerTags = false
    var searchDownvotedTags = false
    var searchExpungedGalleries = false
    var disableLanguageFilter = false
    var disableUploaderFilter = false
    var disableTagFilter = false

    var enableMinRating = false
    var minRating = 2

    var enablePageRange = false
    var pageFrom = ""
    var pageTo = ""

    /// SearchLayout.mSearchMode: SEARCH_MODE_IMAGE shows ImageSearchLayout instead of the
    /// keyword cards; 图片搜索 / 关键字搜索 toggles it.
    var showsImageSearch = false
    /// ImageSearchLayout's picked image: the bytes uploaded as `sfile`, and its preview.
    var pickedImage: PickedSearchImage?
    var imageUseSimilarity = true
    var imageOnlyCovers = false
    var imageShowExpunged = false

    /// ImageSearchLayout.formatListUrlBuilder; nil until an image is picked (请先选择图片).
    var imageSearchQuery: ImageSearchQuery? {
        pickedImage.map {
            ImageSearchQuery(imageData: $0.data, filename: $0.filename, useSimilarity: imageUseSimilarity,
                             onlyCovers: imageOnlyCovers, showExpunged: imageShowExpunged)
        }
    }

    var isEnabled: Bool { enableAdvance }

    func isCategorySelected(_ cat: EhCategory) -> Bool {
        selectedCategories & cat.rawValue != 0
    }

    mutating func toggleCategory(_ cat: EhCategory) {
        selectedCategories ^= cat.rawValue
    }

    mutating func longPressCategory(_ cat: EhCategory) {
        if isCategorySelected(cat) {
            selectedCategories = cat.rawValue
        } else {
            selectedCategories = EhCategory.all.rawValue & ~cat.rawValue
        }
    }

    var advanceSearchValue: Int {
        guard enableAdvance else { return -1 }
        var value = 0
        if searchGalleryName { value |= 0x001 }
        if searchGalleryTags { value |= 0x002 }
        if searchGalleryDescription { value |= 0x004 }
        if searchTorrentFilenames { value |= 0x008 }
        if onlyShowWithTorrents { value |= 0x010 }
        if searchLowPowerTags { value |= 0x020 }
        if searchDownvotedTags { value |= 0x040 }
        if searchExpungedGalleries { value |= 0x080 }
        if disableLanguageFilter { value |= 0x100 }
        if disableUploaderFilter { value |= 0x200 }
        if disableTagFilter { value |= 0x400 }
        return value
    }

    var categoryValue: Int { selectedCategories == EhCategory.all.rawValue ? 0 : selectedCategories }

    var minRatingValue: Int {
        guard enableAdvance, enableMinRating else { return -1 }
        return minRating
    }

    var pageFromValue: Int {
        guard enableAdvance, enablePageRange else { return -1 }
        return Int(pageFrom) ?? -1
    }

    var pageToValue: Int {
        guard enableAdvance, enablePageRange else { return -1 }
        return Int(pageTo) ?? -1
    }

    mutating func restore(advanceSearch: Int, minRating: Int, pageFrom: Int, pageTo: Int) {
        if advanceSearch >= 0 {
            enableAdvance = true
            searchGalleryName = advanceSearch & 0x001 != 0
            searchGalleryTags = advanceSearch & 0x002 != 0
            searchGalleryDescription = advanceSearch & 0x004 != 0
            searchTorrentFilenames = advanceSearch & 0x008 != 0
            onlyShowWithTorrents = advanceSearch & 0x010 != 0
            searchLowPowerTags = advanceSearch & 0x020 != 0
            searchDownvotedTags = advanceSearch & 0x040 != 0
            searchExpungedGalleries = advanceSearch & 0x080 != 0
            disableLanguageFilter = advanceSearch & 0x100 != 0
            disableUploaderFilter = advanceSearch & 0x200 != 0
            disableTagFilter = advanceSearch & 0x400 != 0
        } else {
            enableAdvance = false
        }
        if minRating >= 2 && minRating <= 5 {
            enableMinRating = true
            self.minRating = minRating
        } else {
            enableMinRating = false
        }
        if pageFrom > 0 || pageTo > 0 {
            enablePageRange = true
            self.pageFrom = pageFrom > 0 ? String(pageFrom) : ""
            self.pageTo = pageTo > 0 ? String(pageTo) : ""
        } else {
            enablePageRange = false
        }
    }
}


/// History and tag rows edit only the draft. Link rows navigate without submitting it.
struct GalleryQuerySuggestionRows: View {
    let query: String
    let completionText: String
    let history: [String]
    let identifierPrefix: String
    let onRemoveHistory: ((String) -> Void)?
    let onPickHistory: (String) -> Void
    let onPickTag: (String) -> Void
    let onOpenLink: ((GallerySearchLink) -> Void)?

    @State private var match: (query: String, rows: [GalleryListViewModel.TagSuggestionItem])?

    private struct SuggestionRequest: Equatable {
        let text: String
        let databaseGeneration: Int
    }

    private var matchingHistory: [String] {
        GallerySearchQuery.matchingSuggestionHistory(history, query: query)
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            if let onOpenLink, let link = GallerySearchLink(query) {
                Button { onOpenLink(link) } label: {
                    row(symbol: "book", title: "打开画廊")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifierPrefix + "-link")
                Divider().padding(.leading, 48)
            }
            ForEach(matchingHistory, id: \.self) { term in
                // Tap and long press as the list's rows take them (GalleryRow).
                row(symbol: "clock", title: term)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        EhDiagnostics.log("search suggestions: history row tapped")
                        onPickHistory(term)
                    }
                    .onLongPressGesture(minimumDuration: 0.5) {
                        EhDiagnostics.log("search suggestions: history row long-pressed")
                        onRemoveHistory?(term)
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(identifierPrefix + "-history")
                    .accessibilityAction { onPickHistory(term) }
                    .accessibilityAction(named: Text("删除搜索记录")) { onRemoveHistory?(term) }
                Divider().padding(.leading, 48)
            }

            if let match, match.query == completionText {
                ForEach(match.rows) { item in
                    Button {
                        EhDiagnostics.log("search suggestions: tag row tapped, current=\(match.query == completionText)")
                        guard match.query == completionText else { return }
                        onPickTag(item.english)
                    } label: {
                        row(symbol: "tag", title: item.english,
                            translation: AppSettings.shared.showTagTranslations ? item.chinese : nil)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(identifierPrefix + "-tag")
                    Divider().padding(.leading, 48)
                }
            }
        }
        // 标签库加载完成或更新时 loadGeneration 会变：加载期间取到的空建议要重取
        .task(id: SuggestionRequest(text: completionText,
                                    databaseGeneration: EhTagDatabase.shared.loadGeneration)) { [completionText] in
            guard let suffix = GallerySearchQuery.suggestionLookup(completionText) else {
                match = nil
                return
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled else { return }
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let rows = EhOfflineUIFixture.advancedDraftTagSuggestions(for: suffix) {
                match = (completionText, rows)
                return
            }
            #endif
            let rows = EhTagDatabase.shared.suggest(suffix).map {
                GalleryListViewModel.TagSuggestionItem(chinese: $0.chinese, english: $0.english)
            }
            guard !Task.isCancelled else { return }
            // Counts only: what was typed stays out of the log.
            EhDiagnostics.log("search suggestions: \(suffix.count) characters looked up, \(rows.count) tags, "
                              + "\(matchingHistory.count) history rows, database loaded=\(EhTagDatabase.shared.isLoaded)")
            match = (completionText, rows)
        }
    }

    private func row(symbol: String, title: String, translation: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let translation, !translation.isEmpty, translation != title {
                    Text(translation).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Resolve only gallery identifiers; never fetch or open the pasted URL itself.
enum GallerySearchLink: Hashable {
    case detail(gid: Int64, token: String)
    case page(gid: Int64, token: String, index: Int)

    init?(_ raw: String) {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: String
        if let url = URLComponents(string: input), let scheme = url.scheme?.lowercased() {
            guard ["http", "https"].contains(scheme),
                  let host = url.host?.lowercased(),
                  [EhURL.domainE, EhURL.domainEX, EhURL.domainLofi].contains(host),
                  url.user == nil, url.password == nil, url.port == nil else { return nil }
            path = url.percentEncodedPath
            guard path.hasPrefix("/g/") || path.hasPrefix("/mpv/") || path.hasPrefix("/s/") else { return nil }
        } else {
            path = input
        }

        if path.range(of: #"\A(?:(?:/g/|/mpv/))?[0-9]+/[0-9a-f]{10}/?\z"#, options: .regularExpression) != nil,
           let detail = GalleryDetailUrlParser.parseLoose(path), detail.gid > 0 {
            self = .detail(gid: detail.gid, token: detail.token)
            return
        }
        if path.range(of: #"\A(?:/s/)?[0-9a-f]{10}/[0-9]+-[0-9]+/?\z"#, options: .regularExpression) != nil,
           let page = GalleryPageUrlParser.parseLoose(path.hasPrefix("/s/") ? path : "/s/" + path),
           page.gid > 0, (0..<Int(Int32.max)).contains(page.page) {
            self = .page(gid: page.gid, token: page.pToken, index: page.page)
            return
        }
        return nil
    }
}

/// Loading and detail share a single Back step. Cancellation prevents a
/// response from reopening a link after the user has returned to search.
struct GallerySearchLinkPage: View {
    let link: GallerySearchLink
    let destination: (GalleryInfo) -> WorkspaceGalleryDestination
    @State private var resolved: GalleryInfo?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            switch link {
            case let .detail(gid, token):
                destination(.init(gid: gid, token: token)).view()
            case let .page(gid, token, index):
                if let resolved {
                    destination(resolved).view()
                } else {
                    VStack(spacing: 16) {
                        if failed {
                            Text("无法解析图片链接")
                            Button("重试") {
                                failed = false
                                attempt += 1
                            }
                            .accessibilityIdentifier("gallery-link-retry")
                        } else {
                            ProgressView("正在解析图片链接")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ehPushedPageHeader("图片链接")
                    .task(id: attempt) { await resolve(gid: gid, token: token, index: index) }
                }
            }
        }
    }

    private func resolve(gid: Int64, token: String, index: Int) async {
        do {
            let galleryToken: String
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.enabled {
                galleryToken = try EhOfflineUIFixture.resolveSearchLink(gid: gid, token: token, index: index)
            } else {
                galleryToken = try await EhAPI.shared.getGalleryToken(gid: gid, gtoken: token, page: index)
            }
            #else
            galleryToken = try await EhAPI.shared.getGalleryToken(gid: gid, gtoken: token, page: index)
            #endif
            try Task.checkCancellation()
            resolved = .init(gid: gid, token: galleryToken)
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// An image picked for ImageSearchLayout. Like Android, a picked file is uploaded as it is
/// (JPEG, PNG, GIF); any other format (HEIC from the photo library) is re-encoded as JPEG 90.
nonisolated struct PickedSearchImage: @unchecked Sendable {
    let data: Data
    let filename: String
    /// `preview`: decoded no larger than `image_search_max_size` needs.
    let preview: CGImage

    nonisolated static func prepare(_ raw: Data) -> PickedSearchImage? {
        guard let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 720,
              ] as CFDictionary) else { return nil }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        if let type, let ext = [UTType.jpeg: "jpg", .png: "png", .gif: "gif"][type] {
            return PickedSearchImage(data: raw, filename: "image.\(ext)", preview: preview)
        }
        guard let full = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 4096,
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, full, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return PickedSearchImage(data: output as Data, filename: "image.jpg", preview: preview)
    }
}
