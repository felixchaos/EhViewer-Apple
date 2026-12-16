import Foundation
import SQLite3
import EhModels
import EhSettings
import EhDownload

/// Query syntax shared by browsing interfaces. Focus, token appearance and the
/// decision to submit stay with the caller.
nonisolated enum GallerySearchQuery {
    static let suggestionHistoryLimit = 100

    static func matchingSuggestionHistory(_ history: [String], query: String) -> [String] {
        guard !query.isEmpty else { return Array(history.prefix(suggestionHistoryLimit)) }
        let pattern = query + "%"
        return history.prefix(suggestionHistoryLimit).filter {
            !$0.utf8.elementsEqual(query.utf8) && sqlite3_strlike(pattern, $0, 0) == 0
        }
    }

    /// Lookup spans the plain words after the last qualified/completed term.
    /// Its range intentionally differs from the single-word insertion range.
    static func suggestionLookup(_ text: String) -> String? {
        let fromEnd = text.split(separator: " ", omittingEmptySubsequences: false)
            .reversed().drop(while: \.isEmpty)
        let suffix = fromEnd.prefix { !$0.contains(":") && !$0.contains("$") }
        let phrase = suffix.reversed().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.isEmpty ? nil : phrase
    }

    /// The text a field stands for while an input method composes in it. A pinyin keyboard keeps
    /// the typed letters as marked text and shows them in syllable groups ("s ch" for "sch"):
    /// the separators (U+2006, a thin space, on iOS 27) are its display, not input, and a space cannot be
    /// typed into a composition. Android's composing text carries the bare letters, so SearchBar
    /// suggests tags for them as they are typed.
    /// - Parameter marked: the composition's range in `text`, in UTF-16 units.
    static func textWithoutCompositionSpaces(_ text: String, marked: NSRange?) -> String {
        guard let marked, marked.length > 0 else { return text }
        let source = text as NSString
        guard marked.location >= 0, NSMaxRange(marked) <= source.length else { return text }
        let composing = String(String.UnicodeScalarView(
            source.substring(with: marked).unicodeScalars.filter { !CharacterSet.whitespaces.contains($0) }))
        return source.replacingCharacters(in: marked, with: composing)
    }

    static func insertingSuggestion(_ suggestion: String, into draft: String, localDownload: Bool = false) -> String {
        let parts = suggestion.split(separator: ":", omittingEmptySubsequences: false)
        let token: String
        if !localDownload, parts.count == 2, !parts[1].isEmpty,
           let prefix = parts[0] == "location" ? "loc:" : EhTagDatabase.namespaceToPrefix[String(parts[0])] {
            token = prefix + "\"" + parts[1] + "$\""
        } else {
            token = suggestion
        }
        guard let separator = draft.lastIndex(of: " ") else { return token }
        let retained = String(draft[..<separator].reversed().drop(while: { $0 == " " }).reversed())
        return retained.isEmpty ? token : retained + "  " + token
    }

    static func fieldQuery(tokens: [String], text: String) -> String {
        let typed = text.trimmingCharacters(in: .whitespaces)
        return (tokens + (typed.isEmpty ? [] : [typed])).joined(separator: " ")
    }

    static func tokensAfterSubmitting(_ tokens: [String], text: String) -> [String] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, !tokens.contains(typed) else { return tokens }
        return tokens + [typed]
    }

    nonisolated struct Field: Equatable {
        let tokens: [String]
        let text: String

        var submittedQuery: String {
            GallerySearchQuery.tokensAfterSubmitting(tokens, text: text).joined(separator: " ")
        }

        var suggestionQuery: String {
            (tokens + (text.isEmpty ? [] : [text])).joined(separator: " ")
        }

        static func restoredOnCancel(_ lastApplied: Field?) -> Field {
            lastApplied ?? .init(tokens: [], text: "")
        }

        /// A restored literal used to live before newly selected chips. Keep
        /// that order, but put a truly unsent trailing draft after the new tag,
        /// just as before the refill change.
        func queryPickingTag(_ tag: String, lastApplied: Field?) -> String? {
            guard !tag.isEmpty, !tokens.contains(tag) else { return nil }
            let applied = lastApplied?.text.trimmingCharacters(in: .whitespaces) ?? ""
            let literal = text.trimmingCharacters(in: .whitespaces)
            guard !applied.isEmpty, !literal.isEmpty else {
                return Field(tokens: tokens + [tag], text: text).submittedQuery
            }

            let tail = literal.hasPrefix(applied) ? literal.dropFirst(applied.count) : nil
            if let tail, tail.isEmpty || tail.first?.isWhitespace == true {
                guard !GallerySearchQuery.containsTerm(tag, in: applied) else { return nil }
                return Field(tokens: tokens + [applied, tag], text: String(tail)).submittedQuery
            }

            // An edited literal no longer has a reliable old draft boundary.
            // Preserve its exact order and append the explicit selection.
            guard !GallerySearchQuery.containsTerm(tag, in: literal) else { return nil }
            return Field(tokens: tokens + [literal, tag], text: "").submittedQuery
        }

    }

    fileprivate static func firstTerm(in text: Substring) -> (end: String.Index, complete: Bool) {
        var inQuotes = false
        var end = text.startIndex
        while end < text.endIndex {
            let character = text[end]
            if character.isWhitespace && !inQuotes { break }
            if character == "\"" { inQuotes.toggle() }
            text.formIndex(after: &end)
        }
        return (end, !inQuotes)
    }

    fileprivate static func containsTerm(_ tag: String, in query: String) -> Bool {
        var rest = query[...]
        while !rest.isEmpty {
            let (end, _) = firstTerm(in: rest)
            if rest[..<end] == tag { return true }
            rest = rest[end...].drop(while: \.isWhitespace)
        }
        return false
    }

    /// The editor's chips always precede its text. Promote only the leading
    /// recognized qualifiers and leave the suffix untouched. A token after
    /// plain text, an unfinished quote, or an unusual separator stays literal.
    static func restoredField(_ query: String, knownQualifiers: Set<String> = []) -> Field {
        var tokens: [String] = []
        var rest = query[...]
        while !rest.isEmpty {
            let (end, complete) = firstTerm(in: rest)
            let term = rest[..<end]
            guard complete, let colon = term.firstIndex(of: ":"),
                  knownQualifiers.contains(term[..<colon].lowercased()),
                  term.index(after: colon) < term.endIndex else { break }
            if end == rest.endIndex {
                tokens.append(String(term))
                rest = rest[end...]
                break
            }
            let next = rest.index(after: end)
            guard rest[end] == " ", next < rest.endIndex, !rest[next].isWhitespace else { break }
            tokens.append(String(term))
            rest = rest[next...]
        }
        return Field(tokens: tokens, text: String(rest))
    }

    static func exactTag(_ tag: String) -> String {
        guard let colon = tag.firstIndex(of: ":") else { return "\"\(tag)$\"" }
        let namespace = String(tag[tag.startIndex..<colon])
        let value = String(tag[tag.index(after: colon)...])
        guard !namespace.isEmpty, !value.isEmpty else { return "\"\(tag)$\"" }
        return "\(namespace):\"\(value)$\""
    }
}

/// The draft belongs to a workspace, not to the view presenting its editor.
nonisolated struct WorkspaceQueryEditor<Value: Equatable> {
    private(set) var applied: Value
    private(set) var draft: Value

    init(_ applied: Value) {
        self.applied = applied
        draft = applied
    }

    mutating func edit(_ draft: Value) { self.draft = draft }
    mutating func cancel() { draft = applied }

    @discardableResult
    mutating func apply(_ value: Value) -> Bool {
        let changed = applied != value
        applied = value
        draft = value
        return changed
    }
}

/// Owned by one mounted gallery workspace. The typed field is not the
/// request: cancel only restores the editor, and paging reads the commit.
nonisolated struct GalleryQuerySession {
    private let knownQualifiers: Set<String>
    private(set) var query: String
    private(set) var submittedQuery: String?
    private(set) var filters: GalleryListRequest.Filters
    private var editor: WorkspaceQueryEditor<GallerySearchQuery.Field>
    var draft: GallerySearchQuery.Field { editor.draft }
    private var seeded: Bool

    init(query: String = "", filters: GalleryListRequest.Filters = .init(),
         knownQualifiers: Set<String> = []) {
        self.knownQualifiers = knownQualifiers
        self.query = query
        self.filters = filters
        let field = GallerySearchQuery.restoredField(query, knownQualifiers: knownQualifiers)
        editor = .init(field)
        seeded = !query.isEmpty
    }

    mutating func seed(_ query: String) {
        guard !seeded, submittedQuery == nil, !query.isEmpty else { return }
        seeded = true
        apply(query)
    }

    mutating func commit(_ query: String, filters: GalleryListRequest.Filters) {
        submittedQuery = query
        self.filters = filters
        apply(query)
    }

    private mutating func apply(_ query: String) {
        self.query = query
        editor.apply(GallerySearchQuery.restoredField(query, knownQualifiers: knownQualifiers))
    }

    mutating func edit(_ field: GallerySearchQuery.Field) { editor.edit(field) }
    mutating func cancelDraft() { editor.cancel() }

    func queryPickingTag(_ tag: String) -> String? {
        draft.queryPickingTag(tag, lastApplied: editor.applied)
    }
}

/// Supported Quick Search options. A rating alone opens the advanced request
/// gate with a zero option mask: it must not turn on name, tag or page filters.
/// ListUrlBuilder's image search fields: the picked image (ImageSearchLayout.mImagePath) and the
/// layout's three options. One pick is one search; it compares by identity, not by its bytes.
nonisolated struct ImageSearchQuery: Sendable, Hashable {
    let id = UUID()
    let imageData: Data
    let filename: String
    /// search_uss 使用相似搜索 (fs_similar), checked by default.
    var useSimilarity = true
    /// search_osc 只搜索封面 (fs_covers).
    var onlyCovers = false
    /// search_se 显示被删除的画廊 (fs_exp).
    var showExpunged = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.useSimilarity == rhs.useSimilarity
            && lhs.onlyCovers == rhs.onlyCovers && lhs.showExpunged == rhs.showExpunged
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(useSimilarity)
        hasher.combine(onlyCovers)
        hasher.combine(showExpunged)
    }
}

nonisolated struct GalleryBrowseSearch: Equatable, Hashable {
    let query: String
    let savedCategory: Int?
    let savedMinimumRating: Int?
    let explicitFilters: GalleryListRequest.Filters?
    /// An image search applied from the panel (SearchLayout SEARCH_MODE_IMAGE).
    private(set) var imageSearch: ImageSearchQuery?

    init(imageSearch: ImageSearchQuery) {
        self.init(query: "")
        self.imageSearch = imageSearch
    }

    static func validMinimumRating(_ value: Int?) -> Int? {
        guard let value, (2...5).contains(value) else { return nil }
        return value
    }

    var hasSavedFilters: Bool { savedCategory != nil || savedMinimumRating != nil || explicitFilters != nil }
    var showsResults: Bool {
        imageSearch != nil || !query.isEmpty || explicitFilters?.supportsKeywordlessSearch == true
    }

    var initialFilters: GalleryListRequest.Filters {
        if let explicitFilters { return explicitFilters }
        return .init(category: savedCategory ?? 0, advanceSearch: savedMinimumRating == nil ? -1 : 0,
              minRating: savedMinimumRating ?? -1)
    }

    init(query: String, savedCategory: Int? = nil, savedMinimumRating: Int? = nil) {
        self.query = query
        explicitFilters = nil
        let all = EhCategory.all.rawValue
        if !query.isEmpty, let savedCategory, savedCategory > 0,
           savedCategory != all, (savedCategory & ~all) == 0 {
            self.savedCategory = savedCategory
        } else {
            self.savedCategory = nil
        }
        self.savedMinimumRating = query.isEmpty ? nil : Self.validMinimumRating(savedMinimumRating)
    }

    init(query: String, applying filters: GalleryListRequest.Filters) {
        self.query = ListUrlBuilder.sanitizeKeyword(query)
        savedCategory = nil
        savedMinimumRating = nil
        explicitFilters = filters.normalizedAdvancedSearch
    }

    /// Standalone list screens use the historical Quick Search URL encoding
    /// and category/legacy advanced gates. Only score validation is shared
    /// with the browse route; dormant bounds and flag bits are not activated.
    func standaloneURL(site: EhSite, storedCategory: Int, legacyAdvanced: Bool) -> String {
        let host = EhURL.host(for: site)
        guard var components = URLComponents(string: host) else { return host }
        var items = [URLQueryItem(name: "f_search", value: query)]
        if storedCategory > 0 {
            let excluded = EhCategory.all.rawValue ^ storedCategory
            items.append(URLQueryItem(name: "f_cats", value: String(excluded)))
        }
        if let savedMinimumRating {
            items.append(URLQueryItem(name: "f_srdd", value: String(savedMinimumRating)))
            items.append(URLQueryItem(name: "f_sr", value: "on"))
        }
        if legacyAdvanced || savedMinimumRating != nil {
            items.append(URLQueryItem(name: "advsearch", value: "1"))
        }
        components.queryItems = items
        return components.url?.absoluteString ?? host
    }
}

/// Immutable description of a list's source and applied filters. It has no UI,
/// global settings, network or cache dependency: a browsing session supplies
/// the site and uses the same description to request and cache its response.
nonisolated struct GalleryListRequest: Sendable {
    nonisolated enum Source: Sendable, Hashable {
        case home
        case subscription
        case popular
        case toplist(period: Int)
        case search(keyword: String)
        case tag(keyword: String)
        case favorites(slot: Int)
        /// ListUrlBuilder.MODE_IMAGE_SEARCH: the first page uploads the picked image.
        case imageSearch(ImageSearchQuery)
    }

    nonisolated struct Filters: Sendable, Hashable {
        var mode: ListUrlBuilder.Mode = .normal
        /// The existing cache used the settings search mode's raw value,
        /// which differs from the protocol mode (e.g. subscription: 1 vs 5).
        var cacheMode = 0
        var category = 0
        var advanceSearch = -1
        var minRating = -1
        var pageFrom = -1
        var pageTo = -1

        static let subscriptionSearch = Self(mode: .subscription, cacheMode: 1)

        var supportsKeywordlessSearch: Bool {
            if mode == .subscription { return true }
            guard mode == .normal else { return false }
            return category > 0 || (advanceSearch >= 0 &&
                (minRating >= 2 || pageFrom > 0 || pageTo > 0 || advanceSearch & ~0x003 != 0))
        }

        var normalizedAdvancedSearch: Self {
            var result = self
            let all = EhCategory.all.rawValue
            if category <= 0 || category == all || category & ~all != 0 { result.category = 0 }
            if advanceSearch < 0 {
                result.advanceSearch = -1
                result.minRating = -1
                result.pageFrom = -1
                result.pageTo = -1
            } else {
                result.minRating = GalleryBrowseSearch.validMinimumRating(minRating) ?? -1
                if pageFrom <= 0 { result.pageFrom = -1 }
                if pageTo <= 0 { result.pageTo = -1 }
            }
            return result
        }

        fileprivate var cacheSignature: String {
            "\(cacheMode)|\(category)|\(advanceSearch)|\(minRating)|\(pageFrom)-\(pageTo)"
        }
    }

    let source: Source
    let filters: Filters
    let favoriteKeyword: String?
    let scopedFavorite: Bool

    init(source: Source, filters: Filters = .init(), favoriteKeyword: String? = nil, scopedFavorite: Bool = false) {
        self.source = source
        self.filters = filters
        self.favoriteKeyword = favoriteKeyword
        self.scopedFavorite = scopedFavorite
    }

    func pageURL(_ page: Int, site: EhSite) -> String {
        switch source {
        case .home:
            return buildListURL(mode: filters.mode, page: page, site: site)
        case .subscription:
            return buildListURL(mode: .subscription, page: page, site: site)
        case .popular:
            return EhURL.popularUrl(for: site)
        case .toplist(let period):
            return EhURL.topListUrl(period: period, page: page)
        case .search(let keyword):
            return buildListURL(mode: filters.mode, keyword: keyword, page: page, site: site)
        case .tag(let keyword):
            return buildListURL(mode: .tag, keyword: keyword, page: page, site: site)
        case .favorites(let slot):
            return buildFavoritesURL(slot: slot, parameter: "page=\(page)", site: site)
        case .imageSearch:
            return EhURL.imageLookupUrl(for: site)
        }
    }

    func jumpBaseURL(site: EhSite) -> String {
        if case .favorites(let slot) = source {
            if scopedFavorite { return buildFavoritesURL(slot: slot, parameter: "", site: site) }
            // Existing jumps without a server cursor omit the favorites search.
            let baseURL = EhURL.favoritesUrl(for: site)
            return slot < 0 ? baseURL : "\(baseURL)?favcat=\(slot)"
        }
        return pageURL(0, site: site)
    }

    func dateSeekBaseURL(site: EhSite) -> String? {
        switch source {
        case .home, .search, .tag: return pageURL(0, site: site)
        default: return nil
        }
    }

    func favoritesDateURL(day: String, site: EhSite) -> String? {
        guard case let .favorites(slot) = source else { return nil }
        return buildFavoritesURL(slot: slot, parameter: "seek=\(day)", site: site)
    }

    /// The first page with the server-side order switch: `order` is `f` (按收藏时间) or
    /// `p` (按上传时间), sent as `inline_set=fs_f|fs_p` (FavoriteListSortDialog.kt:29-33,
    /// GalleryInfoContentHelper.refreshSort appends it to the first page's URL).
    func favoritesSortURL(order: String, site: EhSite) -> String? {
        guard case .favorites = source else { return nil }
        let first = pageURL(0, site: site)
        return first + (first.contains("?") ? "&" : "?") + "inline_set=fs_\(order)"
    }

    func cacheKey(page: Int) -> String {
        switch source {
        case .home: return "home:\(filters.cacheSignature):\(page)"
        case .subscription: return "watched:\(filters.cacheSignature):\(page)"
        case .popular: return "popular:\(page)"
        case .toplist(let period): return "toplist:\(period):\(page)"
        case .search(let keyword): return "search:\(keyword):\(filters.cacheSignature):\(page)"
        case .tag(let keyword): return "tag:\(keyword):\(page)"
        case .favorites(let slot): return "fav:\(slot):\(favoriteKeyword ?? ""):\(page):\(scopedFavorite)"
        case .imageSearch(let query): return "image:\(query.id):\(page)"
        }
    }

    private func buildListURL(
        mode: ListUrlBuilder.Mode, keyword: String? = nil, page: Int, site: EhSite
    ) -> String {
        var builder = ListUrlBuilder()
        builder.mode = mode
        builder.keyword = keyword
        builder.pageIndex = page
        builder.category = filters.category
        builder.advanceSearch = filters.advanceSearch
        builder.minRating = filters.minRating
        builder.pageFrom = filters.pageFrom
        builder.pageTo = filters.pageTo
        return builder.build(site: site)
    }

    private func buildFavoritesURL(slot: Int, parameter: String, site: EhSite) -> String {
        let baseURL = EhURL.favoritesUrl(for: site)
        if scopedFavorite, var components = URLComponents(string: baseURL) {
            var items = slot < 0 ? [] : [URLQueryItem(name: "favcat", value: String(slot))]
            if let equals = parameter.firstIndex(of: "=") {
                items.append(URLQueryItem(name: String(parameter[..<equals]),
                                          value: String(parameter[parameter.index(after: equals)...])))
            }
            if let favoriteKeyword, !favoriteKeyword.isEmpty {
                items.append(URLQueryItem(name: "f_search", value: favoriteKeyword))
                items += ["sn", "st", "sf"].map { URLQueryItem(name: $0, value: "on") }
            }
            components.queryItems = items
            // Favorite endpoints decode '+' as a space even when it is literal.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return components.url?.absoluteString ?? baseURL
        }
        var url = slot < 0 ? "\(baseURL)?\(parameter)" : "\(baseURL)?favcat=\(slot)&\(parameter)"
        if let keyword = favoriteKeyword, !keyword.isEmpty {
            let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
            url += "&f_search=\(encoded)"
        }
        return url
    }
}

extension GalleryListRequest.Source {
    /// The tag route's displayed seed isn't a free-text submission. Preserve
    /// its endpoint and identity until the user explicitly applies a query.
    nonisolated static func tagRoute(source: Self, submittedQuery: String?) -> Self {
        guard let submittedQuery else { return source }
        return submittedQuery.isEmpty ? .home : .search(keyword: submittedQuery)
    }
}

// MARK: - In-app tag workspaces

/// A frozen source for a new workspace. Browsing state is private to the new
/// shell, while actual downloads, favorites and history continue to share data.
@MainActor enum GallerySearchHistory {
    private static let key = "ehSearchHistory"
    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func record(_ raw: String) -> [String] {
        let query = ListUrlBuilder.sanitizeKeyword(raw)
        guard !query.isEmpty else { return load() }
        let retained = load().filter { $0 != query }
        let rows = Array(([query] + retained).prefix(GallerySearchQuery.suggestionHistoryLimit))
        UserDefaults.standard.set(rows, forKey: key)
        return rows
    }

    static func remove(_ query: String) -> [String] {
        let rows = load().filter { $0 != query }
        UserDefaults.standard.set(rows, forKey: key)
        return rows
    }
}

/// Local download search is not online tag syntax. A single space may be
/// part of a tag name; two consecutive whitespace characters separate tags.
nonisolated struct DownloadLocalSearch {
    let query: String
    private let clauses: [TagClause]

    init(_ input: String) {
        query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let separated = query.replacingOccurrences(of: #"[ \t\r\n\u000B\u000C]{2,}"#,
                                                    with: "\u{1F}", options: .regularExpression)
        clauses = separated.split(separator: "\u{1F}").map { TagClause(String($0)) }
    }

    func matches(_ gallery: GalleryInfo, fallbackTags: () -> [String]) -> Bool {
        if query.isEmpty { return true }
        let title = (gallery.titleJpn ?? "") + (gallery.title ?? "")
        if title.range(of: query, options: .literal) != nil { return true }
        let suppliedTags = (gallery.simpleTags ?? []).filter { !$0.isEmpty }
        let tags = (suppliedTags.isEmpty ? fallbackTags() : suppliedTags).map(TagClause.init)
        return !clauses.isEmpty && clauses.allSatisfy { clause in
            !clause.name.isEmpty && tags.contains { tag in
                (clause.namespace == nil || clause.namespace == tag.namespace) && tag.name.contains(clause.name)
            }
        }
    }

    private struct TagClause {
        let namespace: String?
        let name: String

        init(_ raw: String) {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let separator = tag.firstIndex(of: ":") {
                namespace = String(tag[..<separator])
                name = String(tag[tag.index(after: separator)...])
            } else {
                namespace = nil
                name = tag
            }
        }
    }
}

/// What a pinned gallery list loads: the tag a detail page opened, or a cloud
/// 收藏夹. GalleryDetailScene.onTagClick always starts a GalleryListScene for
/// the tag (ListUrlBuilder.MODE_TAG), wherever the detail came from.
nonisolated struct TagWorkspaceOrigin: Hashable {
    nonisolated enum Scope: Hashable {
        case browse
        case cloudFavorites(Int)
    }

    let scope: Scope

    static let browse = Self(scope: .browse)

    func selecting(_ tag: String) -> TagWorkspaceRoute {
        .init(origin: self, tags: [tag])
    }

    var cloudSlot: Int? {
        if case .cloudFavorites(let slot) = scope { slot } else { nil }
    }
}

nonisolated struct TagWorkspaceRoute: Hashable {
    let origin: TagWorkspaceOrigin
    let tags: [String]

    /// Additional terms are editable within this layer. Its tag cannot be
    /// removed by clearing the editor.
    func query(adding extra: String = "") -> String {
        var result = ListUrlBuilder.sanitizeKeyword(extra).trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in tags {
            let exact = GallerySearchQuery.exactTag(tag)
            if !GallerySearchQuery.containsTerm(exact, in: result) {
                result = result.isEmpty ? exact : result + " " + exact
            }
        }
        return result
    }

    func request(extra: String, filters: GalleryListRequest.Filters) -> GalleryListRequest {
        let keyword = query(adding: extra)
        if let slot = origin.cloudSlot {
            return .init(source: .favorites(slot: slot), favoriteKeyword: keyword, scopedFavorite: true)
        }
        if tags.count == 1, extra.isEmpty, filters == .init(), let tag = tags.first {
            // Preserve the established canonical endpoint for an unconstrained
            // tag list; any additional option uses f_search.
            return .init(source: .tag(keyword: tag))
        }
        return .init(source: .search(keyword: keyword), filters: filters)
    }

    /// A server cursor is pagination data, not permission to drop the source
    /// or query. Reattach only navigation parameters to the pinned request.
    func preservingScope(of url: String, extra: String, filters: GalleryListRequest.Filters, site: EhSite) -> String {
        let descriptor = request(extra: extra, filters: filters)
        let pinned = descriptor.pageURL(0, site: site)
        guard var target = URLComponents(string: pinned),
              let supplied = URLComponents(string: url) else { return pinned }
        if case .tag = descriptor.source,
           supplied.path.hasPrefix(target.path + "/"),
           let page = Int(supplied.path.dropFirst(target.path.count + 1)), page > 0 {
            target.path += "/\(page)"
        }
        // `inline_set` is the favorites order switch, sent once with a first page.
        let names = Set(["page", "next", "prev", "seek", "jump", "inline_set"])
        let nav = supplied.queryItems?.filter { names.contains($0.name) } ?? []
        var items = (target.queryItems ?? []).filter { existing in
            !nav.contains { $0.name == existing.name }
                && !(existing.name == "page" && nav.contains { $0.name != "page" })
        }
        items += nav
        if !items.isEmpty { target.queryItems = items }
        target.percentEncodedQuery = target.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return target.url?.absoluteString ?? pinned
    }
}
