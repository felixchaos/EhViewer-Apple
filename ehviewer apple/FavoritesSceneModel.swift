//
//  FavoritesSceneModel.swift
//  ehviewer apple
//
//  State and actions of the iOS Favorites page (Android FavoritesScene.kt):
//  the shown 收藏夹 and keyword, search mode, selection, FAB actions, the
//  收藏夹 drawer and its dialogs. FavoritesScene only draws this model.
//

#if os(iOS)
import SwiftUI
import EhModels
import EhAPI
import EhParser
import EhSettings
import EhDatabase

@MainActor
@Observable
final class FavoritesSceneModel {
    /// FavListUrlBuilder.FAV_CAT_LOCAL / FAV_CAT_ALL.
    static let localSlot = -2
    static let cloudSlot = -1

    /// A tag layer opened from a favorites detail page. It pins the scope;
    /// the drawer still switches 收藏夹 inside it.
    let workspaceRoute: TagWorkspaceRoute?

    /// -2 本地收藏, -1 云端收藏, 0-9 a cloud 收藏夹.
    private(set) var slot: Int
    /// The applied search (FavListUrlBuilder.mKeyword).
    private(set) var keyword = ""

    // MARK: SearchBar

    /// SearchBar STATE_SEARCH_LIST (FavoritesScene.mSearchMode).
    private(set) var isSearching = false
    var draft = ""
    private(set) var searchHistory: [String] = []

    // MARK: FAB, drawer, selection

    var isFabExpanded = false
    var isDrawerOpen = false
    /// EasyRecyclerView custom choice mode.
    private(set) var isSelecting = false
    private(set) var checked: Set<Int64> = []

    // MARK: Data

    /// Settings.getFavCat / getFavCount, refreshed by every cloud page.
    private(set) var names: [String]
    private(set) var counts: [Int]
    private(set) var localCount = 0
    private(set) var localRows: [GalleryInfo] = []
    private(set) var hasLoadedLocal = false
    private(set) var localError: String?
    /// Cloud pages are loaded, paged and jumped by one list model per 收藏夹.
    private(set) var cloud: GalleryListViewModel
    /// FavoritesParser.Result.favOrder of the last page: `f` or `p`.
    private(set) var favOrder: String?
    private(set) var resultCount: String?
    @ObservationIgnored private var firstHref: String?
    @ObservationIgnored private var lastHref: String?
    @ObservationIgnored private var cloudGeneration = 0
    /// A random pick or a batch change is in flight.
    private(set) var isWorking = false
    @ObservationIgnored private var needsRefresh = false

    // MARK: Dialogs and navigation

    enum Dialog: Equatable {
        case delete, move, sort, defaultSlot, dateJump, pageJump
    }
    var dialog: Dialog?
    /// mModifyGiList: the galleries a delete or move acts on.
    @ObservationIgnored private var modifyList: [GalleryInfo] = []
    var openedGallery: WorkspaceGalleryDestination?
    /// The first row's id after a page jump to the top.
    var scrollAnchor: Int64?

    init(workspaceRoute: TagWorkspaceRoute?) {
        self.workspaceRoute = workspaceRoute
        let slot: Int
        if let workspaceRoute {
            slot = workspaceRoute.origin.scope == .localFavorites
                ? Self.localSlot : (workspaceRoute.origin.cloudSlot ?? Self.cloudSlot)
        } else {
            // FavoritesScene.onInit: mUrlBuilder.setFavCat(Settings.getRecentFavCat()).
            let saved = AppSettings.shared.recentFavCat
            slot = (Self.localSlot...9).contains(saved) ? saved : Self.cloudSlot
        }
        self.slot = slot
        names = (0..<10).map { AppSettings.shared.favCatName($0) }
        counts = (0..<10).map { AppSettings.shared.favCount($0) }
        // The cloud list's request closure needs `self`; it replaces this placeholder.
        cloud = GalleryListViewModel()
        cloud = makeCloudViewModel()
    }

    var isLocal: Bool { slot == Self.localSlot }
    var isWorkspace: Bool { workspaceRoute != nil }

    /// The current 收藏夹's name (FavoritesScene.updateSearchBar).
    var slotName: String { name(of: slot) }

    func name(of slot: Int) -> String {
        switch slot {
        case 0..<10: names[slot]
        case Self.localSlot: "本地收藏"
        default: "云端收藏"
        }
    }

    /// favorites_title / favorites_title_2. A tag layer shows its pinned terms as the keyword.
    var title: String {
        let shown = workspaceRoute?.query(adding: keyword) ?? keyword
        return shown.isEmpty ? slotName : "\(slotName) - \(shown)"
    }

    /// favorites_search_bar_hint.
    var hint: String { "搜索 \(slotName)" }

    /// 云端收藏 counts the sum of the 10 收藏夹 (mFavCountSum).
    var cloudCount: Int { counts.reduce(0, +) }

    // MARK: Rows

    var rows: [GalleryInfo] {
        isLocal ? localRows : cloud.galleries
    }

    var isLoading: Bool {
        isLocal ? !hasLoadedLocal : cloud.isLoading
    }

    var errorText: String? {
        isLocal ? localError : cloud.errorMessage
    }

    /// ContentHelper.canGoTo: only while the list itself is shown.
    var canGoTo: Bool { !rows.isEmpty && !isWorking }

    /// FavoritesAdapter rows: pages are shown when the setting asks (GalleryAdapter.java:211-243).
    func pagesText(_ gallery: GalleryInfo) -> String? {
        AppSettings.shared.showGalleryPages && gallery.pages > 0 ? "\(gallery.pages)P" : nil
    }

    // MARK: Loading

    private var cloudRoute: TagWorkspaceRoute {
        let scope = TagWorkspaceOrigin.Scope.cloudFavorites(isLocal ? Self.cloudSlot : slot)
        // A plain page uses an unpinned route so its keyword is sent with sn/st/sf,
        // like FavListUrlBuilder.build.
        return workspaceRoute?.retargeted(to: scope) ?? TagWorkspaceRoute(origin: .init(scope: scope), tags: [])
    }

    private var cloudMode: GalleryListRequest.Source { .favorites(slot: isLocal ? Self.cloudSlot : slot) }

    private func makeCloudViewModel() -> GalleryListViewModel {
        cloudGeneration &+= 1
        let generation = cloudGeneration
        // Favorites are never filtered (EhEngine.getFavorites → fillGalleryList(filter: false)).
        return GalleryListViewModel(filterGalleries: { _ in 0 }, listRequest: { [weak self] url in
            let page = try await Self.fetchPage(url)
            self?.record(page, generation: generation)
            return page.galleryListResult
        }, workspaceRoute: cloudRoute)
    }

    /// One favorites page with its 收藏夹 names, counts, order and First/Last links.
    static func fetchPage(_ url: String) async throws -> FavoritesParser.FavResult {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            return .init(galleryListResult: try EhOfflineUIFixture.listResponse(url))
        }
        #endif
        return try await download(url)
    }

    @concurrent
    nonisolated private static func download(_ url: String) async throws -> FavoritesParser.FavResult {
        let html = try await EhAPI.shared.fetchHTML(url: url)
        return try FavoritesParser.parse(html)
    }

    /// GetFavoritesListener.onSuccess: Settings.putFavCat / putFavCount, then the scene keeps the result.
    private func record(_ page: FavoritesParser.FavResult, generation: Int) {
        guard generation == cloudGeneration else { return }
        for index in 0..<10 where !page.catArray[index].isEmpty {
            names[index] = page.catArray[index]
            counts[index] = page.countArray[index]
            AppSettings.shared.setFavCatName(index, page.catArray[index])
            AppSettings.shared.setFavCount(index, page.countArray[index])
        }
        favOrder = page.favOrder
        firstHref = page.firstHref
        lastHref = page.lastHref
        resultCount = page.galleryListResult.resultCount
    }

    /// mHelper.firstRefresh: once, when the page first shows.
    func start() {
        searchHistory = GallerySearchHistory.load()
        loadCloudIfNeeded()
    }

    private func loadCloudIfNeeded() {
        guard !isLocal, !cloud.hasLoadedGalleries, !cloud.isLoading else { return }
        cloud.loadGalleries(mode: cloudMode)
    }

    /// mHelper.refresh. Local rows follow the database on their own.
    func refresh() {
        guard !isLocal else { return }
        cloud.refresh(mode: cloudMode)
    }

    var hasMore: Bool { !isLocal && cloud.hasMore }

    func loadMore() async {
        guard !isLocal else { return }
        await cloud.loadMore(mode: cloudMode)
    }

    func refreshAsync() async {
        // Pull to refresh is off while selecting (onIntoCustomChoice).
        guard !isLocal, !isSelecting else { return }
        await cloud.refreshAsync(mode: cloudMode)
    }

    struct LocalQuery: Equatable {
        let keyword: String
        let context: CloudFavoriteContext?
    }

    /// What the local list observes, or nil when it is not shown.
    func localQuery(active: Bool) -> LocalQuery? {
        guard active, isLocal else { return nil }
        return .init(keyword: keyword,
                     context: isWorkspace ? GalleryActionService.shared.cloudFavoriteContext : nil)
    }

    /// onGetFavoritesLocal: all local favorites, or EhDB.searchLocalFavorites(keyword).
    /// A tag layer reads every record and filters them by its pinned terms and the keyword.
    func observeLocal(_ query: LocalQuery) async {
        do {
            let search = workspaceRoute == nil ? query.keyword : ""
            for try await records in EhDatabase.shared.observeLocalFavorites(query: search) {
                guard !Task.isCancelled else { return }
                let galleries = records.map { $0.toGalleryInfo() }
                if let workspaceRoute, let context = query.context {
                    localRows = workspaceRoute.projectLocalLibrary(to: .localFavorites, records: galleries,
                                                                   query: query.keyword, context: context)
                } else {
                    localRows = galleries
                }
                localError = nil
                hasLoadedLocal = true
                pruneChecked()
            }
        } catch {
            guard !Task.isCancelled else { return }
            localError = EhError.localizedMessage(for: error)
            hasLoadedLocal = true
        }
    }

    /// The drawer's 本地收藏 count (mFavLocalCount).
    func observeLocalCount() async {
        do {
            for try await ids in EhDatabase.shared.observeLocalFavoriteIDs() {
                guard !Task.isCancelled else { return }
                localCount = ids.count
            }
        } catch {
            debugLog("[Favorites] Local count observation failed: \(error)")
        }
    }

    // MARK: Lifecycle signals

    func activeChanged(_ active: Bool) {
        if !active {
            isSearching = false
            isDrawerOpen = false
            dialog = nil
        } else if needsRefresh {
            needsRefresh = false
            refresh()
        }
    }

    func cloudFavoriteChanged(gid: Int64, slot changed: Int) {
        guard !isLocal else { return }
        cloud.applyCloudFavoriteChange(gid: gid, slot: changed, mode: cloudMode)
        pruneChecked()
    }

    func accountChanged(active: Bool) {
        guard cloud.retireAccountRows(mode: cloudMode), !isLocal else { return }
        pruneChecked()
        if active { refresh() } else { needsRefresh = true }
    }

    func siteChanged(active: Bool) {
        if active { refresh() } else { needsRefresh = true }
    }

    // MARK: SearchBar

    /// onClickTitle / onClickRightIcon outside search: enterSearchMode.
    func enterSearch() {
        guard !isSelecting, !isSearching else { return }
        isFabExpanded = false
        draft = keyword
        searchHistory = GallerySearchHistory.load()
        isSearching = true
    }

    func exitSearch() {
        guard isSearching else { return }
        isSearching = false
        draft = keyword
    }

    /// SearchBar.applySearch: trimmed, empty ignored (setAllowEmptySearch(false)),
    /// recorded in the search history, then onApplySearch.
    func submitSearch() {
        guard !isSelecting else { return }
        let query = ListUrlBuilder.sanitizeKeyword(draft)
        guard !query.isEmpty else { return }
        searchHistory = GallerySearchHistory.record(query)
        isSearching = false
        apply(keyword: query)
    }

    func removeHistory(_ query: String) {
        searchHistory = GallerySearchHistory.remove(query)
    }

    func pickHistory(_ query: String) {
        draft = query
    }

    func pickTag(_ tag: String) {
        draft = GallerySearchQuery.insertingSuggestion(tag, into: draft)
    }

    private func apply(keyword query: String) {
        keyword = query
        draft = query
        if !isLocal {
            cloud.applyQuickSearchSnapshot(GalleryBrowseSearch(query: query))
        }
    }

    // MARK: Drawer

    /// The right drawer is locked only while selecting (onIntoCustomChoice).
    var canOpenDrawer: Bool { !isSelecting }

    /// onItemClick in the drawer: position - 2 is the 收藏夹. The same one is ignored;
    /// another leaves search, drops the keyword and loads the new one.
    func chooseSlot(_ newSlot: Int) {
        guard !isSelecting, newSlot != slot else { return }
        isSearching = false
        keyword = ""
        draft = ""
        slot = newSlot
        checked = []
        firstHref = nil
        lastHref = nil
        favOrder = nil
        resultCount = nil
        if !isWorkspace {
            AppSettings.shared.recentFavCat = newSlot
        }
        if !isLocal {
            cloud = makeCloudViewModel()
            cloud.loadGalleries(mode: cloudMode)
        }
        isDrawerOpen = false
    }

    /// The heart-box action: Settings.putDefaultFavSlot(which - 2).
    func chooseDefaultSlot(item index: Int) {
        dialog = nil
        AppSettings.shared.defaultFavSlot = index - 2
    }

    var defaultSlotItems: [String] { ["让我选择", "本地收藏"] + names }

    // MARK: Rows

    func tap(_ gallery: GalleryInfo) {
        if isSelecting {
            toggle(gallery.gid)
        } else if !isWorking {
            openedGallery = destination(for: gallery)
        }
    }

    /// onItemLongClick: not in search mode; enters selection and toggles the row.
    func longPress(_ gallery: GalleryInfo) {
        guard !isSearching else { return }
        if !isSelecting { enterSelection() }
        toggle(gallery.gid)
    }

    func isChecked(_ gallery: GalleryInfo) -> Bool { checked.contains(gallery.gid) }

    func destination(for gallery: GalleryInfo) -> WorkspaceGalleryDestination {
        if isLocal {
            let origin = TagWorkspaceOrigin(scope: .localFavorites,
                                            query: workspaceRoute?.origin.query ?? keyword, candidates: rows)
            let route = workspaceRoute?.retargeted(to: .localFavorites, candidates: rows)
            return .init(gallery: gallery, origin: origin, route: route, extra: keyword,
                         filters: route?.origin.filters ?? .init())
        }
        if let workspaceRoute {
            let origin = cloudRoute.origin
            return .init(gallery: gallery, origin: origin,
                         route: .init(origin: origin, tags: workspaceRoute.tags),
                         extra: keyword, filters: cloud.appliedFilters)
        }
        return .init(gallery: gallery, origin: .init(scope: .cloudFavorites(slot), query: keyword))
    }

    // MARK: Selection

    /// onIntoCustomChoice: selection FABs, expanded, autoCancel off; drawers lock.
    private func enterSelection() {
        isSelecting = true
        isSearching = false
        isDrawerOpen = false
        isFabExpanded = true
    }

    /// onOutOfCustomChoice.
    func exitSelection() {
        guard isSelecting else { return }
        isSelecting = false
        checked = []
        isFabExpanded = false
    }

    private func toggle(_ gid: Int64) {
        if checked.contains(gid) { checked.remove(gid) } else { checked.insert(gid) }
        // onItemCheckedStateChanged: none checked leaves selection.
        if checked.isEmpty { exitSelection() }
    }

    var isAllChecked: Bool { !rows.isEmpty && checked.count == rows.count }

    /// selectAll: all checked leaves selection, else checks every row.
    func selectAll() {
        if isAllChecked {
            exitSelection()
        } else {
            if !isSelecting { enterSelection() }
            checked = Set(rows.map(\.gid))
        }
    }

    private func pruneChecked() {
        guard isSelecting else { return }
        let present = Set(rows.map(\.gid))
        checked.formIntersection(present)
        if checked.isEmpty { exitSelection() }
    }

    private var checkedGalleries: [GalleryInfo] { rows.filter { checked.contains($0.gid) } }

    /// The primary FAB: leaves selection, else toggles the column.
    func primaryFab() {
        if isSelecting { exitSelection() } else { isFabExpanded.toggle() }
    }

    /// onBackPressed: drawer, selection, FAB column, search, in that order.
    var handlesBack: Bool { isDrawerOpen || isSelecting || isFabExpanded || isSearching || dialog != nil }

    func back() {
        if dialog != nil { dialog = nil }
        else if isDrawerOpen { isDrawerOpen = false }
        else if isSelecting { exitSelection() }
        else if isFabExpanded { isFabExpanded = false }
        else if isSearching { exitSearch() }
    }

    // MARK: Normal FAB items (onClickSecondaryFab, not in selection)

    /// 0: showGoToDialog. Pages < 0 is a cursor list: the date jump, which needs a next page.
    func goTo() {
        isFabExpanded = false
        guard canGoTo else { return }
        if !isLocal && cloud.totalPages < 0 {
            guard let next = cloud.nextHref, !next.isEmpty else {
                EhToast.info("当前列表没有更多数据")
                return
            }
            dialog = .dateJump
        } else {
            dialog = .pageJump
        }
    }

    /// The page jump's hint (go_to_hint). Local favorites are one page.
    var pageJumpHint: String { "第 1 页，共 \(pageCount) 页" }

    private var pageCount: Int { isLocal ? 1 : max(cloud.totalPages, 1) }

    /// showPageJumpDialog's OK: 非法数字 / 越界, else goTo(page).
    func jump(toPage text: String) {
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)) else {
            EhToast.failure("非法数字")
            return
        }
        let page = number - 1
        guard page >= 0, page < pageCount else {
            EhToast.failure("越界")
            return
        }
        dialog = nil
        if isLocal {
            scrollAnchor = rows.first?.gid
        } else {
            cloud.goToPage(page, mode: cloudMode)
        }
    }

    /// JumpDateSelector → onTimeSelected: the append is built onto nextHref (jumpHrefBuild).
    func jump(append: String) {
        guard !append.isEmpty else { return }
        dialog = nil
        cloud.goToJump(append, mode: cloudMode)
    }

    /// 5: RandomFavorite over the whole 收藏夹, then opens the detail.
    func randomAll() {
        isFabExpanded = false
        guard canGoTo else { return }
        if isLocal {
            if let gallery = rows.randomElement() { openedGallery = destination(for: gallery) }
            return
        }
        isWorking = true
        let generation = cloudGeneration
        Task {
            defer { isWorking = false }
            do {
                let picked = try await randomCloudFavorite()
                guard generation == cloudGeneration, let picked else { return }
                openedGallery = destination(for: picked)
            } catch {
                guard generation == cloudGeneration, !(error is CancellationError) else { return }
                EhToast.failure(EhError.localizedMessage(for: error))
            }
        }
    }

    /// RandomFavorite.doInBackground for cloud favorites (FavoritesScene.kt:1597-1643):
    /// newest and oldest gid from the First and Last pages, then a page from a random
    /// `next=` cursor between them.
    private func randomCloudFavorite() async throws -> GalleryInfo? {
        let loaded = cloud.galleries
        let firstHref = firstHref.flatMap { $0.isEmpty ? nil : $0 }
        let lastHref = lastHref.flatMap { $0.isEmpty ? nil : $0 }
        let first: GalleryInfo
        let last: GalleryInfo
        let base: String
        var fetched: [GalleryInfo] = []
        switch (firstHref, lastHref) {
        case (nil, nil):
            // Only one page.
            return loaded.randomElement()
        case let (firstHref?, nil):
            // At the last page.
            guard let oldest = loaded.last,
                  let newest = try await Self.fetchPage(firstHref).galleryListResult.galleries.first
            else { return loaded.randomElement() }
            first = newest
            last = oldest
            base = firstHref
        case let (nil, lastHref?):
            // At the first page.
            fetched = try await Self.fetchPage(lastHref).galleryListResult.galleries
            guard let newest = loaded.first, let oldest = fetched.last else { return loaded.randomElement() }
            first = newest
            last = oldest
            base = lastHref
        case let (firstHref?, lastHref?):
            fetched = try await Self.fetchPage(lastHref).galleryListResult.galleries
            guard let oldest = fetched.last,
                  let newest = try await Self.fetchPage(firstHref).galleryListResult.galleries.first
            else { return loaded.randomElement() }
            first = newest
            last = oldest
            base = lastHref
        }
        let difference = first.gid - last.gid
        let block = difference / 50
        // Android divides by `block` unguarded; a short span has no blocks to pick from.
        guard block > 0 else { return (loaded + fetched).randomElement() }
        let cursor = first.gid - difference / block * Int64.random(in: 0..<block) + 1
        guard let url = Self.cursorURL(base, next: cursor) else { return loaded.randomElement() }
        return try await Self.fetchPage(url).galleryListResult.galleries.randomElement()
    }

    /// Android strips "&prev=1" from the Last link and appends "&next=<gid>".
    private static func cursorURL(_ href: String, next: Int64) -> String? {
        guard var components = URLComponents(string: href) else { return nil }
        var items = (components.queryItems ?? []).filter { $0.name != "prev" && $0.name != "next" }
        items.append(URLQueryItem(name: "next", value: String(next)))
        components.queryItems = items
        return components.url?.absoluteString
    }

    /// 6: RandomFavorite.random, from the rows already loaded.
    func randomFromPage() {
        isFabExpanded = false
        guard let gallery = rows.randomElement() else { return }
        openedGallery = destination(for: gallery)
    }

    /// 7: FavoriteListSortDialog. Cloud only, and only once a page has told the order;
    /// local favorites have no sort.
    func showSort() {
        isFabExpanded = false
        guard !isLocal, sortChecked != nil else { return }
        dialog = .sort
    }

    var sortChecked: Int? {
        switch favOrder {
        case "f": 0
        case "p": 1
        default: nil
        }
    }

    /// updateSort → mHelper.refreshSort: the first page with `inline_set=fs_f|fs_p`.
    func chooseSort(item index: Int) {
        dialog = nil
        let request = cloudRoute.request(extra: keyword, filters: cloud.appliedFilters)
        guard let url = request.favoritesSortURL(order: index == 0 ? "f" : "p",
                                                 site: AppSettings.shared.gallerySite) else { return }
        cloud.goToFavoritesHref(url, mode: cloudMode)
    }

    // MARK: Selection FAB items

    /// 2: CommonOperations.startDownload, then selection ends.
    func download(using setup: DownloadSetupNavigation?) {
        let galleries = checkedGalleries
        exitSelection()
        guard !galleries.isEmpty else { return }
        setup?(DownloadSetupRequest(galleries: galleries))
    }

    /// 3: the 删除收藏 dialog.
    func askDelete() {
        modifyList = checkedGalleries
        guard !modifyList.isEmpty else { return }
        dialog = .delete
    }

    var modifyCount: Int { modifyList.count }

    /// DeleteDialogHelper: local rows leave the database; cloud ones are removed on the server.
    func confirmDelete() {
        dialog = nil
        let galleries = modifyList
        modifyList = []
        exitSelection()
        if isLocal {
            for gallery in galleries {
                do { try GalleryActionService.shared.removeLocalFavorite(gid: gallery.gid) }
                catch { debugLog("[Favorites] Local delete failed gid=\(gallery.gid): \(error)") }
            }
        } else {
            modifyCloud(galleries, to: -1)
        }
    }

    func cancelModify() {
        dialog = nil
        modifyList = []
    }

    /// 4: the 移动收藏 dialog.
    func askMove() {
        modifyList = checkedGalleries
        guard !modifyList.isEmpty else { return }
        dialog = .move
    }

    var moveItems: [String] { ["本地收藏"] + names }

    /// MoveDialogHelper: item 0 is 本地收藏, the rest are 收藏夹 0-9. The same one is ignored.
    func move(toItem index: Int) {
        let destination = index == 0 ? Self.localSlot : index - 1
        let source = slot
        dialog = nil
        guard source != destination else {
            modifyList = []
            return
        }
        let galleries = modifyList
        modifyList = []
        exitSelection()
        if source == Self.localSlot {
            moveLocalToCloud(galleries, slot: destination)
        } else if destination == Self.localSlot {
            // Cloud to local: putLocalFavorites, then remove them from the cloud.
            for gallery in galleries { Self.putLocalFavorite(gallery) }
            modifyCloud(galleries, to: -1)
        } else {
            modifyCloud(galleries, to: destination)
        }
    }

    /// METHOD_MODIFY_FAVORITES: one request for every gid, then the list reloads.
    private func modifyCloud(_ galleries: [GalleryInfo], to destination: Int) {
        guard !galleries.isEmpty else { return }
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        let generation = cloudGeneration
        let url = EhURL.favoritesUrl(for: AppSettings.shared.gallerySite)
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await context.perform(current: { actions.cloudFavoriteContext }, request: {
                    _ = try await EhAPI.shared.modifyFavorites(url: url, gidArray: galleries.map(\.gid),
                                                               dstCat: destination)
                }, commit: {
                    for gallery in galleries { actions.recordCloudFavorite(gid: gallery.gid, slot: destination) }
                })
            } catch is CloudFavoriteContext.Superseded {
                return
            } catch {
                // ContentLayout.onGetException over shown rows: a toast, the list stays.
                if actions.isCurrentCloudFavoriteContext(context) {
                    EhToast.failure(EhError.localizedMessage(for: error))
                }
                return
            }
            guard generation == cloudGeneration else { return }
            refresh()
        }
    }

    /// METHOD_ADD_FAVORITES_RANGE. Each local copy goes only once its cloud add succeeded,
    /// so a failure keeps it (AddFavoritesListener.onFailure restores them).
    private func moveLocalToCloud(_ galleries: [GalleryInfo], slot destination: Int) {
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        isWorking = true
        Task {
            defer {
                isWorking = false
                // moveLocalFavoriteToCloud remembers the target 收藏夹; this page still shows 本地收藏.
                if !isWorkspace { AppSettings.shared.recentFavCat = slot }
            }
            for gallery in galleries {
                do {
                    try await actions.moveLocalFavoriteToCloud(gid: gallery.gid, token: gallery.token,
                                                               slot: destination, context: context)
                } catch is CloudFavoriteContext.Superseded {
                    return
                } catch {
                    EhToast.failure(EhError.localizedMessage(for: error))
                    return
                }
            }
        }
    }

    /// EhDB.putLocalFavorites for one gallery, without the single-add toast.
    private static func putLocalFavorite(_ gallery: GalleryInfo) {
        var record = LocalFavoriteRecord(gid: gallery.gid, token: gallery.token, title: gallery.bestTitle,
                                         category: gallery.category.rawValue, pages: gallery.pages, date: Date())
        record.titleJpn = gallery.titleJpn
        record.thumb = gallery.thumb
        record.posted = gallery.posted
        record.uploader = gallery.uploader
        record.rating = gallery.rating
        record.simpleTags = gallery.simpleTags
        record.simpleLanguage = gallery.simpleLanguage
        do { try EhDatabase.shared.insertLocalFavorite(record) }
        catch { debugLog("[Favorites] Local add failed gid=\(gallery.gid): \(error)") }
    }
}
#endif
