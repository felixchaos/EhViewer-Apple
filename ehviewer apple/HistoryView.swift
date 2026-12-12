//
//  HistoryView.swift
//  ehviewer apple
//
//  浏览历史视图 (对齐 Android HistoryScene)
//

import SwiftUI
import EhModels
import EhDownload
import EhDatabase
import EhSettings

struct HistoryView: View {
    @Environment(\.ehTagWorkspaceNavigation) private var workspaceNavigation
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    private let workspaceRoute: TagWorkspaceRoute?
    @State private var vm = HistoryViewModel()
    /// An imported gallery has no detail page; it opens in the reader.
    @State private var resumeItem: ReaderLaunch?
    /// 待选收藏夹的画廊（没设默认收藏夹时）
    @State private var pendingFavorite: GalleryInfo?
    /// 被推入父导航栈时，不创建自己的 NavigationStack，避免嵌套
    private var isPushed: Bool = false
    #if os(iOS)
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @Environment(\.galleryViewportSize) private var viewport
    @State private var paneWidth: CGFloat = 0
    @State private var gridAnchor: Int64?
    /// The gallery a card opened.
    @State private var openedGallery: WorkspaceGalleryDestination?
    @State private var isConfirmingClear = false
    /// The card a long press asked about (下载 / 收藏).
    @State private var pressedRecord: HistoryRecord?
    #else
    @State private var isSearching = false
    @State private var searchFocus = false
    @State private var pendingClear: HistoryViewModel.ClearRequest?
    private var searchText: String { vm.searchText }
    #endif

    private var observationLimit: Int? {
        workspaceIsActive && scenePhase == .active ? AppSettings.shared.historyInfoSize : nil
    }

    init(isPushed: Bool = false, workspaceRoute: TagWorkspaceRoute? = nil) {
        self.isPushed = isPushed
        self.workspaceRoute = workspaceRoute
    }

    var body: some View {
        content
            .task(id: observationLimit) {
                guard let limit = observationLimit else { return }
                await vm.observeHistory(limit: limit)
            }
            .onChange(of: workspaceIsActive) { _, active in
                if !active { dismissTransientState() }
            }
            .ehWindowOverlay(isPresented: pendingFavorite != nil) {
                if let gallery = pendingFavorite {
                    FavoriteSlotPicker(
                        onSelect: { slot in
                            pendingFavorite = nil
                            Task {
                                if slot == -1 {
                                    GalleryActionService.shared.addLocalFavorite(gallery: gallery)
                                } else {
                                    try? await GalleryActionService.shared.addFavorite(
                                        gid: gallery.gid, token: gallery.token, slot: slot
                                    )
                                }
                            }
                        },
                        onCancel: { pendingFavorite = nil }
                    )
                }
            }
            .ehReaderModal($resumeItem)
    }

    private func download(_ gallery: GalleryInfo) {
        downloadSetup?(DownloadSetupRequest(galleries: [gallery]))
    }

    /// CommonOperations.addToFavorites: the default 收藏夹, else ask which one.
    private func favorite(_ gallery: GalleryInfo) {
        Task {
            if await GalleryActionService.shared.quickFavorite(gallery: gallery) == .needsPicker {
                pendingFavorite = gallery
            }
        }
    }

    private func readImported(_ record: HistoryRecord) {
        guard resumeItem == nil else { return }
        resumeItem = ReaderLaunch(gid: record.gid, token: record.token, pages: record.pages)
    }
}

#if os(iOS)
// MARK: - iOS: Android HistoryScene

extension HistoryView {
    fileprivate var content: some View {
        let records = vm.visibleRecords(in: workspaceRoute)
        return VStack(spacing: 0) {
            // A Toolbar titled 历史 with one action, 全部清除 (menu/scene_history.xml).
            EhPageHeader(title: "历史") {
                Button { isConfirmingClear = true } label: { EhDrawableIcon("v_clear_all_dark_x24") }
                .accessibilityLabel("全部清除")
                .accessibilityIdentifier("history-clear-all")
                .disabled(!workspaceIsActive)
            }
            if records.isEmpty {
                EhTip(drawable: "big_history", text: "这里是阅读历史", drawablePadding: 16)
            } else {
                historyGrid(records)
            }
        }
        .ehTopAlignedPage()
        .ehCompactHeader()
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { paneWidth = $0 }
        .ehGalleryDestination(item: $openedGallery)
        .ehWindowOverlay(isPresented: isConfirmingClear || pressedRecord != nil) { dialog }
    }

    @ViewBuilder
    private var dialog: some View {
        if isConfirmingClear {
            // showClearAllDialog: a message and one 全部清除 button; a tap outside cancels.
            EhMessageDialog(message: "清除所有阅读历史？", identifier: "history-clear-dialog",
                            buttons: [EhDialogButton("全部清除", identifier: "history-clear-confirm") {
                                isConfirmingClear = false
                                vm.clear(.all)
                            }],
                            onCancel: { isConfirmingClear = false })
        } else if let record = pressedRecord {
            // onItemLongClick: a list titled with the gallery, 下载 / 收藏.
            let gallery = record.toGalleryInfo()
            EhListDialog(title: gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle),
                         items: ["下载", "收藏"], identifier: "history-item-dialog",
                         onSelect: { index in
                             pressedRecord = nil
                             if index == 0 { download(gallery) } else { favorite(gallery) }
                         },
                         onCancel: { pressedRecord = nil })
        }
    }

    fileprivate func dismissTransientState() {
        isConfirmingClear = false
        pressedRecord = nil
    }

    /// One RecyclerView at every width: the detail-card columns, one on phones.
    private func historyGrid(_ records: [HistoryRecord]) -> some View {
        let metrics = GalleryDetailGridMetrics(paneWidth: paneWidth,
            viewport: viewport ?? CGSize(width: paneWidth, height: paneWidth),
            scale: displayScale, detailSize: detailCardWidth)
        let origin = TagWorkspaceOrigin(scope: .history, query: workspaceRoute?.origin.query ?? "",
                                        candidates: records.map { $0.toGalleryInfo() })
        let route = workspaceRoute?.retargeted(to: .history, candidates: origin.candidates)
        let filters = route?.origin.filters ?? .init()
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                     count: max(1, metrics.columns)), spacing: metrics.spacing) {
                ForEach(records, id: \.gid) { record in
                    let gallery = record.toGalleryInfo()
                    let destination = WorkspaceGalleryDestination(gallery: gallery, origin: origin,
                                                                  route: route, extra: "", filters: filters)
                    historyCard(record, gallery: gallery, destination: destination)
                        .id(record.gid)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, metrics.inset)
            .padding(.vertical, 4)
        }
        .scrollPosition(id: $gridAnchor, anchor: .top)
        .ehReflowAnchor($gridAnchor, width: paneWidth, lastID: records.last?.gid)
        .onChange(of: records.map(\.gid)) { old, new in
            // A requery (opening a detail moves its record to the top) keeps the adapter
            // position, as RecyclerView does, not the anchored record wherever it went.
            guard let anchor = gridAnchor, let index = old.firstIndex(of: anchor),
                  index < new.count, new[index] != anchor else { return }
            gridAnchor = new[index]
        }
        .accessibilityIdentifier("history-grid")
        .ehWorkspaceFastScroll(.history, enabled: records.count > 1,
                               position: .init(ids: records.map(\.gid), binding: $gridAnchor))
    }

    private func historyCard(_ record: HistoryRecord, gallery: GalleryInfo,
                             destination: WorkspaceGalleryDestination) -> some View {
        let imported = OfflineGallery.isImported(gid: record.gid, token: record.token)
        return EhGalleryListCard(gallery: gallery, preferJpnTitle: AppSettings.shared.showJpnTitle)
            .onTapGesture { open(record, destination: destination, imported: imported) }
            // An imported gallery cannot be downloaded or favourited.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                if !imported { pressedRecord = record }
            })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("history-card-\(record.gid)")
            .accessibilityAction(named: Text(imported ? "阅读" : "查看详情")) {
                open(record, destination: destination, imported: imported)
            }
            .accessibilityAction(named: Text("下载或收藏")) {
                if !imported { pressedRecord = record }
            }
            // Swiping a card left removes it at once (REACTION_CAN_SWIPE_LEFT, no undo).
            .background {
                HistoryCardDismissGesture { vm.deleteByGid(record.gid) }
                    .allowsHitTesting(false)
            }
    }

    /// Android opens detail; an imported gallery has none, so it opens in the reader.
    private func open(_ record: HistoryRecord, destination: WorkspaceGalleryDestination, imported: Bool) {
        if imported { readImported(record) } else { openedGallery = destination }
    }
}
#else
// MARK: - macOS

extension HistoryView {
    @ViewBuilder fileprivate var content: some View {
        if isPushed {
            historyInnerContent
        } else {
            NavigationStack {
                historyInnerContent
                    .navigationDestination(for: GalleryInfo.self) { gallery in
                        GalleryDetailView(gallery: gallery)
                            .id(gallery.gid)
                    }
                    .ehWorkspaceGalleryDestination()
                    .ehPushedTagSearchDestination()
            }
        }
    }

    fileprivate func dismissTransientState() {
        searchFocus = false
        pendingClear = nil
    }

    private var historyInnerContent: some View {
        let records = vm.visibleRecords(in: workspaceRoute)
        let isFiltered = vm.hasFilter(in: workspaceRoute)
        return VStack(spacing: 0) {
            if isSearching {
                EhSearchBar(
                    text: Binding(get: { vm.searchText }, set: { vm.applyLiveQuery($0) }),
                    tokens: .constant([]), placeholder: "搜索历史",
                    acceptsInput: workspaceIsActive, fieldAccessibilityID: "history-search-field",
                    isFocused: $searchFocus, onSubmit: { searchFocus = false },
                    onClear: { vm.applyLiveQuery("") }, onCancel: closeHistorySearch
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            EhPageHeader(title: "历史") {
                Button(action: toggleHistorySearch) {
                    Image(systemName: isSearching ? "magnifyingglass.circle.fill" : "magnifyingglass")
                }
                .accessibilityLabel(isSearching ? "关闭搜索" : "搜索")
                .accessibilityIdentifier(workspaceRoute == nil ? "history-search-toggle" : "history-workspace-search-toggle")
                .accessibilityHidden(!workspaceIsActive)
                .disabled(!workspaceIsActive)
                if workspaceIsActive, !records.isEmpty {
                    Button(role: .destructive) {
                        pendingClear = vm.clearRequest(in: workspaceRoute)
                    } label: {
                        if isFiltered { Text("清空筛选结果") } else { Text("清空") }
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(EhColor.danger)
                }
            }

            Group {
                if records.isEmpty {
                    if !isFiltered {
                        EhStateView(kind: .empty(symbol: "clock", title: "无阅读记录", message: "此处显示已阅读的画廊"))
                    } else {
                        EhStateView(kind: .empty(symbol: "magnifyingglass", title: "无匹配记录",
                                                 message: "更改关键词，或清空搜索以查看全部记录"))
                    }
                } else {
                    historyList(records)
                }
            }
        }
        .ehTopAlignedPage()
        .animation(.easeInOut(duration: 0.2), value: isSearching)
        .onChange(of: searchFocus) { _, focused in
            if workspaceIsActive, !focused, searchText.isEmpty { closeHistorySearch() }
        }
        .ehCompactHeader()
        .confirmationDialog(clearTitle, isPresented: Binding(
            get: { pendingClear != nil },
            set: { if !$0 { pendingClear = nil } }
        ), titleVisibility: .visible, presenting: pendingClear) { request in
            Button("取消", role: .cancel) {}
            Button(role: .destructive) { vm.clear(request) } label: {
                switch request {
                case .all: Text("清空")
                case .matching: Text("清空筛选结果")
                }
            }
        }
    }

    private var clearTitle: Text {
        if case let .matching(gids) = pendingClear {
            Text("确认删除 \(gids.count) 条筛选结果？")
        } else {
            Text("确认清空所有历史记录？")
        }
    }

    private func toggleHistorySearch() {
        guard workspaceIsActive else { return }
        if isSearching {
            closeHistorySearch()
        } else {
            isSearching = true
            searchFocus = true
        }
    }

    private func closeHistorySearch() {
        isSearching = false
        searchFocus = false
        vm.applyLiveQuery("")
    }

    /// 按「今天 / 昨天 / 更早」分组。
    private func groupedRecords(_ records: [HistoryRecord]) -> [(title: String, records: [HistoryRecord])] {
        let cal = Calendar.current
        var today: [HistoryRecord] = []
        var yesterday: [HistoryRecord] = []
        var earlier: [HistoryRecord] = []
        for r in records {
            if cal.isDateInToday(r.date) { today.append(r) }
            else if cal.isDateInYesterday(r.date) { yesterday.append(r) }
            else { earlier.append(r) }
        }
        return [("今天", today), ("昨天", yesterday), ("更早", earlier)]
            .filter { !$0.1.isEmpty }
    }

    private func historyList(_ records: [HistoryRecord]) -> some View {
        let origin = TagWorkspaceOrigin(scope: .history, query: workspaceRoute?.origin.query ?? searchText,
                                        candidates: records.map { $0.toGalleryInfo() })
        let route = workspaceRoute?.retargeted(to: .history, candidates: origin.candidates)
        let filters = route?.origin.filters ?? .init()
        let tagTap: ((String) -> Void)? = workspaceNavigation.map { navigation in
            { tag in
                navigation.open(route?.descending(into: tag, extra: searchText, filters: filters)
                                ?? origin.selecting(tag))
            }
        }
        return List {
            ForEach(groupedRecords(records), id: \.title) { group in
                Section {
                    ForEach(group.records, id: \.gid) { record in
                        let local = OfflineGallery.isImported(gid: record.gid, token: record.token)
                        let gallery = record.toGalleryInfo()
                        Group {
                            if local {
                                Button { readImported(record) } label: {
                                    historyRow(record, gallery: gallery, local: true, tagTap: tagTap)
                                }
                                .buttonStyle(.plain)
                            } else {
                                let destination = WorkspaceGalleryDestination(gallery: gallery, origin: origin,
                                    route: route, extra: searchText, filters: filters)
                                ZStack {
                                    NavigationLink(value: destination) { EmptyView() }
                                        .opacity(0)
                                    historyRow(record, gallery: gallery, local: false, tagTap: tagTap)
                                }
                            }
                        }
                        .overlay(alignment: .bottom) { EhHairline() }
                        .contextMenu { historyActions(record, gallery: gallery, local: local) }
                    }
                    .onDelete { indices in
                        vm.delete(gids: Set(indices.map { group.records[$0].gid }))
                    }
                } header: {
                    Text(group.title).ehSectionHeader()
                }
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("history-compact-list")
    }

    private func historyRow(_ record: HistoryRecord, gallery: GalleryInfo, local: Bool,
                            tagTap: ((String) -> Void)?) -> some View {
        EhGalleryRow(gallery: gallery,
                     subtitleOverride: local ? "本地图片 · \(formattedTime(record.date))" : formattedTime(record.date),
                     accessory: local ? nil : AnyView(EhRowActionButton(symbol: "play.fill") {
                        readImported(record)
                     }
                     .accessibilityLabel("继续阅读")
                     .accessibilityIdentifier("history-resume-\(record.gid)")),
                     onTagTap: tagTap)
    }

    @ViewBuilder
    private func historyActions(_ record: HistoryRecord, gallery: GalleryInfo, local: Bool) -> some View {
        if !local {
            Button { download(gallery) } label: {
                Label("下载", systemImage: "arrow.down.circle")
            }
            Button { favorite(gallery) } label: {
                Label("收藏", systemImage: "heart")
            }
            Divider()
        }
        Button(role: .destructive) { vm.deleteByGid(record.gid) } label: {
            Label(local ? "删除阅读记录" : "删除", systemImage: "trash")
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
#endif


#if os(iOS)
/// Attach one directional recognizer to the scroll view. SwiftUI DragGesture
/// on each card can monopolize a vertical scroll before establishing its axis.
private struct HistoryCardDismissGesture: UIViewRepresentable {
    let delete: () -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.delete = delete
        anchor.attach()
    }
    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    final class Anchor: UIView {
        var delete: () -> Void = {}
        private weak var swipe: Swipe?

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }

        func attach() {
            guard window != nil else { detach(); return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    guard swipe?.view !== scroll else { return }
                    detach()
                    let recognizer = scroll.gestureRecognizers?.compactMap { $0 as? Swipe }.first ?? Swipe(scroll: scroll)
                    recognizer.anchors.add(self)
                    swipe = recognizer
                    return
                }
                ancestor = view.superview
            }
            detach()
        }

        func detach() {
            guard let swipe else { return }
            self.swipe = nil
            swipe.anchors.remove(self)
            if swipe.anchors.allObjects.isEmpty { swipe.view?.removeGestureRecognizer(swipe) }
        }
    }

    final class Swipe: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
        let anchors = NSHashTable<Anchor>.weakObjects()
        private weak var targetCard: Anchor?

        init(scroll: UIScrollView) {
            super.init(target: nil, action: nil)
            maximumNumberOfTouches = 1
            delegate = self
            addTarget(self, action: #selector(finish(_:)))
            scroll.addGestureRecognizer(self)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            targetCard = anchors.allObjects.first { anchor in
                guard anchor.window != nil else { return false }
                let point = touch.location(in: anchor)
                return anchor.bounds.contains(point) && point.y < 42
            }
            return targetCard != nil
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard targetCard != nil else { return false }
            let speed = velocity(in: view)
            return -speed.x > 2 * abs(speed.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc private func finish(_ sender: UIPanGestureRecognizer) {
            guard sender.state == .ended else { return }
            let distance = translation(in: view)
            if -distance.x >= 100 && -distance.x >= 2 * abs(distance.y) {
                targetCard?.delete()
            }
        }
    }
}
#endif

// MARK: - HistoryRecord Extension

extension HistoryRecord {
    func toGalleryInfo() -> GalleryInfo {
        GalleryInfo(
            gid: gid, token: token,
            title: title, titleJpn: titleJpn, thumb: thumb,
            category: EhCategory(rawValue: category),
            posted: posted, uploader: uploader,
            rating: rating, pages: pages,
            simpleTags: simpleTags, simpleLanguage: simpleLanguage
        )
    }
}

// MARK: - ViewModel

@MainActor
@Observable
class HistoryViewModel {
    var records: [HistoryRecord] = []
    enum ClearRequest {
        case all
        case matching(Set<Int64>)
    }

    private var queryEditor = WorkspaceQueryEditor("")
    var searchText: String { queryEditor.applied }

    /// History is intentionally live: changes are applied immediately, unlike
    /// in the staged Favorites and Downloads editors.
    func applyLiveQuery(_ query: String) { queryEditor.apply(query) }

    func hasFilter(in workspaceRoute: TagWorkspaceRoute?) -> Bool {
        workspaceRoute != nil || !searchText.isEmpty
    }

    func clearRequest(in workspaceRoute: TagWorkspaceRoute?) -> ClearRequest? {
        let gids = Set(visibleRecords(in: workspaceRoute).map(\.gid))
        guard !gids.isEmpty else { return nil }
        // Freeze the displayed scope before confirmation. An observation may
        // add new matching records while the confirmation is on screen.
        return hasFilter(in: workspaceRoute) ? .matching(gids) : .all
    }

    func visibleRecords(in workspaceRoute: TagWorkspaceRoute?) -> [HistoryRecord] {
        if let workspaceRoute {
            let projected = workspaceRoute.projectLocalLibrary(to: .history,
                records: records.map { $0.toGalleryInfo() }, query: searchText,
                context: GalleryActionService.shared.cloudFavoriteContext)
            let gids = Set(projected.map(\.gid))
            return records.filter { gids.contains($0.gid) }
        }
        if searchText.isEmpty {
            return records
        }
        let q = searchText.lowercased()
        return records.filter {
            $0.title.lowercased().contains(q) ||
            ($0.titleJpn?.lowercased().contains(q) ?? false) ||
            ($0.uploader?.lowercased().contains(q) ?? false)
        }
    }

    func observeHistory(limit: Int) async {
        do {
            let history = await ReadingHistoryStore.shared.observeHistory(limit: limit)
            for try await snapshot in history {
                guard !Task.isCancelled else { return }
                records = snapshot
            }
        } catch {
            guard !Task.isCancelled else { return }
            debugLog("Failed to observe history: \(error)")
        }
    }

    func deleteByGid(_ gid: Int64) { delete(gids: [gid]) }

    func delete(gids: Set<Int64>) { clear(.matching(gids)) }

    func clear(_ request: ClearRequest) {
        Task {
            do {
                switch request {
                case .all: try await ReadingHistoryStore.shared.clear()
                case .matching(let gids): try await ReadingHistoryStore.shared.remove(gids)
                }
            } catch {
                debugLog("Failed to remove history: \(error)")
            }
        }
    }
}

#Preview {
    HistoryView()
}
