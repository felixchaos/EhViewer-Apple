//
//  AdvancedSearchView.swift
//  ehviewer apple
//
//  共用高级搜索选项；浏览入口另外提供独立的关键词编辑状态。
//

import SwiftUI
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

// MARK: - 分类定义

private struct CategoryItem: Identifiable {
    let id = UUID()
    let category: EhCategory
    let name: String
    let color: Color
}

private let categoryGrid: [[CategoryItem]] = [
    [CategoryItem(category: .doujinshi, name: "Doujinshi", color: Color(red: 0.957, green: 0.263, blue: 0.212)),
     CategoryItem(category: .manga,     name: "Manga",     color: Color(red: 1.0,   green: 0.596, blue: 0.0))],
    [CategoryItem(category: .artistCG,  name: "Artist CG", color: Color(red: 0.984, green: 0.753, blue: 0.176)),
     CategoryItem(category: .gameCG,    name: "Game CG",   color: Color(red: 0.298, green: 0.686, blue: 0.314))],
    [CategoryItem(category: .western,   name: "Western",   color: Color(red: 0.545, green: 0.765, blue: 0.290)),
     CategoryItem(category: .nonH,      name: "Non-H",     color: Color(red: 0.129, green: 0.588, blue: 0.953))],
    [CategoryItem(category: .imageSet,  name: "Image Set", color: Color(red: 0.247, green: 0.318, blue: 0.710)),
     CategoryItem(category: .cosplay,   name: "Cosplay",   color: Color(red: 0.612, green: 0.153, blue: 0.690))],
    [CategoryItem(category: .asianPorn, name: "Asian Porn", color: Color(red: 0.585, green: 0.459, blue: 0.804)),
     CategoryItem(category: .misc,      name: "Misc",      color: Color(red: 0.941, green: 0.384, blue: 0.573))],
]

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

    mutating func reset() {
        searchMode = .normal
        selectedCategories = EhCategory.all.rawValue
        enableAdvance = false
        searchGalleryName = true
        searchGalleryTags = true
        searchGalleryDescription = false
        searchTorrentFilenames = false
        onlyShowWithTorrents = false
        searchLowPowerTags = false
        searchDownvotedTags = false
        searchExpungedGalleries = false
        disableLanguageFilter = false
        disableUploaderFilter = false
        disableTagFilter = false
        enableMinRating = false
        minRating = 2
        enablePageRange = false
        pageFrom = ""
        pageTo = ""
    }
}

// MARK: - AdvancedSearchView

struct AdvancedSearchView: View {
    @Binding var state: AdvancedSearchState
    var allowsApply: Bool = true
    var query: Binding<String>? = nil
    var queryHistory: [String] = []
    var onRemoveHistory: ((String) -> Void)? = nil
    var linkDestination: ((GalleryInfo) -> WorkspaceGalleryDestination)? = nil
    var onApply: (AdvancedSearchState) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isEditingQuery = false
    @State private var selectedLink: GallerySearchLink?
    private enum FocusedField: Hashable { case query, pageFrom, pageTo }
    @FocusState private var focusedField: FocusedField?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let query {
                    queryBar(query)
                }
                // Keep the form's height and scroll position while editing the query.
                ScrollView {
                    VStack(spacing: 16) {
                        normalSearchCard
                        if state.enableAdvance {
                            advanceOptionsCard
                        }
                    }
                    .padding()
                }
                .opacity(isEditingQuery ? 0 : 1)
                .allowsHitTesting(!isEditingQuery)
                .accessibilityHidden(isEditingQuery)
                .overlay {
                    if isEditingQuery, let query {
                        ScrollView {
                            GalleryQuerySuggestionRows(
                                query: query.wrappedValue, completionText: query.wrappedValue,
                                history: queryHistory, identifierPrefix: "advanced-query",
                                onRemoveHistory: onRemoveHistory,
                                onPickHistory: { query.wrappedValue = $0; focusedField = .query },
                                onPickTag: {
                                    query.wrappedValue = GallerySearchQuery.insertingSuggestion($0, into: query.wrappedValue)
                                    focusedField = .query
                                },
                                onOpenLink: linkDestination == nil ? nil : { link in
                                    focusedField = nil
                                    isEditingQuery = false
                                    selectedLink = link
                                }
                            )
                        }
                        .scrollDismissesKeyboard(.never)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        #if os(iOS)
                        .background(Color(.systemBackground))
                        #else
                        .background(EhColor.background)
                        #endif
                    }
                }
            }
            .navigationDestination(item: $selectedLink) { link in
                if let linkDestination {
                    GallerySearchLinkPage(link: link, destination: linkDestination)
                }
            }
            .ehWorkspaceGalleryDestination()
            .background(Color(.systemGroupedBackground))
            .navigationTitle("搜索选项")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancelSearch)
                        .accessibilityIdentifier("advanced-search-back")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用", action: apply)
                        .disabled(!allowsApply)
                }
                #if os(iOS)
                ToolbarItem(placement: .bottomBar) {
                    Button(role: .destructive) {
                        state.reset()
                    } label: {
                        Label("重置所有选项", systemImage: "arrow.counterclockwise")
                    }
                    .tint(.red)
                }
                #else
                ToolbarItem(placement: .automatic) {
                    Button(role: .destructive) {
                        state.reset()
                    } label: {
                        Label("重置所有选项", systemImage: "arrow.counterclockwise")
                    }
                    .tint(.red)
                }
                #endif
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        .presentationDragIndicator(query == nil ? .visible : .hidden)
        #endif
    }

    private func queryBar(_ query: Binding<String>) -> some View {
        HStack(spacing: 4) {
            if isEditingQuery {
                TextField("搜索标签或标题", text: query)
                    .focused($focusedField, equals: .query)
                    .submitLabel(.search)
                    .onSubmit(apply)
                    .onKeyPress(.escape) {
                        closeQueryEditor()
                        return .handled
                    }
                    .onAppear { focusedField = .query }
                    .accessibilityIdentifier("advanced-search-query-field")
                    .frame(minHeight: 44)
            } else {
                Button {
                    focusedField = nil
                    isEditingQuery = true
                } label: {
                    Text(query.wrappedValue.isEmpty ? "搜索标签或标题" : query.wrappedValue)
                        .foregroundStyle(query.wrappedValue.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("advanced-search-query-open")
            }

            if !query.wrappedValue.isEmpty {
                Button {
                    query.wrappedValue = ""
                    if isEditingQuery { focusedField = .query }
                } label: {
                    Label("清除关键词", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("advanced-search-query-clear")
            }
            if isEditingQuery {
                Button(action: closeQueryEditor) {
                    Label("返回搜索选项", systemImage: "keyboard.chevron.compact.down")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(EhColor.accent)
                .accessibilityIdentifier("advanced-search-return-to-options")
            }
        }
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private func closeQueryEditor() {
        focusedField = nil
        isEditingQuery = false
    }

    private func cancelSearch() {
        focusedField = nil
        dismiss()
    }

    private func apply() {
        guard allowsApply else { return }
        focusedField = nil
        onApply(state)
        dismiss()
    }

    // MARK: - Card 1: Normal Search

    private var normalSearchCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Normal Search")
                .accessibilityIdentifier("advanced-search-normal-title")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            categoryTable.padding(.horizontal, 8)

            Divider().padding(.vertical, 8)

            searchModeGrid.padding(.horizontal, 16)

            Divider().padding(.vertical, 8)

            HStack {
                Spacer()
                Toggle("Enable advanced options", isOn: $state.enableAdvance)
                    .accessibilityIdentifier("advanced-search-enable")
                    .toggleStyle(.switch)
                    .font(.subheadline)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Category Table

    private var categoryTable: some View {
        VStack(spacing: 4) {
            ForEach(Array(categoryGrid.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4) {
                    ForEach(row) { item in
                        categoryButton(item)
                    }
                }
            }
        }
    }

    private func categoryButton(_ item: CategoryItem) -> some View {
        let isSelected = state.isCategorySelected(item.category)
        return Text(item.name)
            .font(.caption.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(isSelected ? item.color : Color(.systemGray5))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture { state.toggleCategory(item.category) }
            .onLongPressGesture { state.longPressCategory(item.category) }
    }

    // MARK: - Search Mode

    private var searchModeGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
            GridRow {
                searchModeRadio(.normal)
                searchModeRadio(.subscription)
            }
            GridRow {
                searchModeRadio(.uploader)
                searchModeRadio(.tag)
            }
        }
    }

    private func searchModeRadio(_ mode: SearchMode) -> some View {
        Button {
            state.searchMode = mode
        } label: {
            HStack(spacing: 6) {
                Image(systemName: state.searchMode == mode ? "largecircle.fill.circle" : "circle")
                    .font(.body)
                    .foregroundColor(state.searchMode == mode ? .accentColor : .secondary)
                Text(LocalizedStringKey(mode.label))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("advanced-search-mode-\(mode.rawValue)")
        .accessibilityAddTraits(state.searchMode == mode ? .isSelected : [])
    }

    // MARK: - Card 2: Advance Options

    private var advanceOptionsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Advanced Options")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            VStack(spacing: 0) {
                advRow {
                    advCheck("Search Gallery Name", isOn: $state.searchGalleryName)
                    advCheck("Search Gallery Tags", isOn: $state.searchGalleryTags)
                }
                advRow {
                    advCheck("Search Gallery Description", isOn: $state.searchGalleryDescription)
                    advCheck("Search Torrent Filenames", isOn: $state.searchTorrentFilenames)
                }
                advRow {
                    advCheck("Only Show With Torrents", isOn: $state.onlyShowWithTorrents)
                    advCheck("Search Low-Power Tags", isOn: $state.searchLowPowerTags)
                }
                advRow {
                    advCheck("Search Downvoted Tags", isOn: $state.searchDownvotedTags)
                    advCheck("Search Expunged Galleries", isOn: $state.searchExpungedGalleries)
                }

                Divider().padding(.vertical, 4)

                HStack {
                    advCheck("Minimum Rating:", isOn: $state.enableMinRating)
                        .accessibilityIdentifier("advanced-search-minimum-rating")
                    Spacer()
                    if state.enableMinRating {
                        Picker("", selection: $state.minRating) {
                            Text("2 stars").tag(2)
                            Text("3 stars").tag(3)
                            Text("4 stars").tag(4)
                            Text("5 stars").tag(5)
                        }
                        .labelsHidden()
                        #if os(iOS)
                        .pickerStyle(.menu)
                        #endif
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)

                HStack {
                    advCheck("Pages:", isOn: $state.enablePageRange)
                        .accessibilityIdentifier("advanced-search-page-range")
                    if state.enablePageRange {
                        Spacer(minLength: 8)
                        TextField("Minimum pages", text: $state.pageFrom)
                            .accessibilityIdentifier("advanced-search-page-from")
                            .focused($focusedField, equals: .pageFrom)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                        Text("to")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Maximum pages", text: $state.pageTo)
                            .accessibilityIdentifier("advanced-search-page-to")
                            .focused($focusedField, equals: .pageTo)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)

                Divider().padding(.vertical, 4)

                Text("Disable default filters for:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)

                HStack(spacing: 4) {
                    advCheck("Language", isOn: $state.disableLanguageFilter)
                    advCheck("Uploader", isOn: $state.disableUploaderFilter)
                    advCheck("Tags", isOn: $state.disableTagFilter)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Helpers

    private func advRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 4) { content() }
            .padding(.horizontal, 16)
            .padding(.vertical, 3)
    }

    private func advCheck(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundColor(isOn.wrappedValue ? .accentColor : .secondary)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}

// MARK: - macOS compat

#if os(macOS)
extension NSColor {
    static var systemGroupedBackground: NSColor { .windowBackgroundColor }
    static var secondarySystemGroupedBackground: NSColor { .controlBackgroundColor }
    static var systemGray5: NSColor { .separatorColor }
}
#endif

#Preview {
    AdvancedSearchView(state: .constant(AdvancedSearchState()), onApply: { _ in })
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
                row(symbol: "clock", title: term)
                    .contentShape(Rectangle())
                    .gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { result in
                        switch result {
                        case .first: onRemoveHistory?(term)
                        case .second: onPickHistory(term)
                        }
                    })
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(identifierPrefix + "-history")
                    .accessibilityAction { onPickHistory(term) }
                    .accessibilityAction(named: Text("删除搜索记录")) { onRemoveHistory?(term) }
                Divider().padding(.leading, 48)
            }

            if let match, match.query == completionText {
                ForEach(match.rows) { item in
                    Button {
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
        .task(id: completionText) { [completionText] in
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
                    .navigationTitle("图片链接")
                    #if os(iOS)
                    .toolbar(.visible, for: .navigationBar)
                    #endif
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
