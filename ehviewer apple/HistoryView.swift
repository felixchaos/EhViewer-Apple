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
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    #if os(iOS)
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @Environment(\.galleryViewportSize) private var viewport
    @State private var paneWidth: CGFloat = 0
    @State private var gridAnchor: Int64?
    @State private var reflowPosition = LibraryReflowPosition()
    @State private var pendingReflow: LibraryReflowPosition.Restoration?
    @State private var wideDestination: WorkspaceGalleryDestination?
    #endif
    private let workspaceRoute: TagWorkspaceRoute?
    @State private var vm = HistoryViewModel()
    private var searchText: String { vm.searchText }
    @State private var isSearching = false
    @State private var searchFocus = false
    /// 点续读钮时直接开阅读器，不经详情页
    @State private var resumeItem: ReaderLaunchItem?
    /// 待选收藏夹的画廊（没设默认收藏夹时）
    @State private var pendingFavorite: GalleryInfo?

    /// 被推入父导航栈时，不创建自己的 NavigationStack，避免嵌套
    private var isPushed: Bool = false

    init(isPushed: Bool = false, workspaceRoute: TagWorkspaceRoute? = nil) {
        self.isPushed = isPushed
        self.workspaceRoute = workspaceRoute
    }

    var body: some View {
        Group {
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
        .task {
            vm.loadHistory()
        }
        .onChange(of: workspaceIsActive) { _, active in
            if !active { searchFocus = false }
        }
        // 阅读器/详情页写入历史后要跟着变——此前切回历史页还是旧的
        .onReceive(NotificationCenter.default.publisher(for: .galleryHistoryChanged)) { _ in
            vm.loadHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .galleryFavoriteChanged)) { _ in
            vm.loadHistory()
        }
    }

    private var historyInnerContent: some View {
        let records = vm.visibleRecords(in: workspaceRoute)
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
            // 紧凑页头：标题与动作同一行。系统大标题会先留一条空导航栏带
            // 再放标题，两处加起来白白吃掉近百点垂直空间。
            EhPageHeader(title: "阅读历史") {
                Button(action: toggleHistorySearch) {
                    Image(systemName: isSearching ? "magnifyingglass.circle.fill" : "magnifyingglass")
                }
                .accessibilityLabel(isSearching ? "关闭搜索" : "搜索")
                .accessibilityIdentifier(workspaceRoute == nil ? "history-search-toggle" : "history-workspace-search-toggle")
                .accessibilityHidden(!workspaceIsActive)
                .disabled(!workspaceIsActive)
                if !vm.records.isEmpty {
                    Button("清空", role: .destructive) { vm.showClearConfirm = true }
                        .font(.system(size: 15))
                        .foregroundStyle(EhColor.danger)
                }
            }

            Group {
                if records.isEmpty {
                    if searchText.isEmpty {
                        EhStateView(kind: .empty(
                            symbol: "clock",
                            title: "无阅读记录",
                            message: "此处显示已阅读的画廊"
                        ))
                    } else {
                        EhStateView(kind: .empty(
                            symbol: "magnifyingglass",
                            title: "无匹配记录",
                            message: "更改关键词，或清空搜索以查看全部记录"
                        ))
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
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                let wasWide = paneWidth >= 600
                let isWide = width >= 600
                if paneWidth > 0, wasWide != isWide {
                    pendingReflow = reflowPosition.restore(fromWide: wasWide, orderedGids: records.map(\.gid))
                    if isWide { gridAnchor = nil }
                }
                paneWidth = width
            }
            .navigationDestination(item: $wideDestination) { $0.view() }
            #endif
            .confirmationDialog("确认清空所有历史记录？", isPresented: $vm.showClearConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    vm.clearAll()
                }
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
    ///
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
        return Group {
            #if os(iOS)
            ScrollViewReader { proxy in
                Group {
                    if paneWidth >= 600 {
                        let metrics = GalleryDetailGridMetrics(paneWidth: paneWidth,
                            viewport: viewport ?? CGSize(width: paneWidth, height: paneWidth),
                            scale: displayScale, detailSize: detailCardWidth)
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
                                                     count: metrics.columns), spacing: metrics.spacing) {
                                ForEach(records, id: \.gid) { record in
                                    let destination = WorkspaceGalleryDestination(gallery: record.toGalleryInfo(),
                                        origin: origin, route: route, extra: searchText, filters: filters)
                                    wideHistoryCard(record, destination: destination, tagTap: tagTap)
                                        .padding(2)
                                        .modifier(LibraryReflowSample(gid: record.gid, wide: true, position: reflowPosition))
                                        .id(record.gid)
                                }
                            }
                            .scrollTargetLayout()
                            .padding(.horizontal, metrics.inset)
                            .padding(.vertical, 4)
                        }
                        .scrollPosition(id: $gridAnchor)
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                            reflowPosition.setViewport($0, wide: true)
                        }
                        .accessibilityIdentifier("history-wide-grid")
                        .ehWorkspaceFastScroll(.history, enabled: records.count > 1)
                    } else {
                        compactList(records, origin: origin, route: route, filters: filters, tagTap: tagTap)
                    }
                }
                .task(id: pendingReflow?.id) {
                    guard let request = pendingReflow else { return }
                    // A layout swap replaces List with a different native scroller.
                    // Restore by record, not a pixel offset from the old layout.
                    await Task.yield()
                    guard !Task.isCancelled, pendingReflow?.id == request.id else { return }
                    proxy.scrollTo(request.gid, anchor: request.anchor)
                    pendingReflow = nil
                }
            }
            #else
            compactList(records, origin: origin, route: route, filters: filters, tagTap: tagTap)
            #endif
        }
        #if os(iOS)
        .ehTabBarAutoHide()
        #endif
        .sheet(item: $pendingFavorite) { gallery in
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
        #if os(iOS)
        .fullScreenCover(item: $resumeItem) { item in
            ImageReaderView(
                gid: item.gid, token: item.token,
                pages: item.pages, initialPage: item.initialPage
            )
            .presentationBackground(.clear)
        }
        #else
        .sheet(item: $resumeItem) { item in
            ImageReaderView(gid: item.gid, token: item.token,
                            pages: item.pages, initialPage: item.initialPage)
                .frame(minWidth: 800, minHeight: 600)
        }
        #endif
    }

    private func compactList(_ records: [HistoryRecord], origin: TagWorkspaceOrigin,
                             route: TagWorkspaceRoute?, filters: GalleryListRequest.Filters,
                             tagTap: ((String) -> Void)?) -> some View {
        List {
            ForEach(groupedRecords(records), id: \.title) { group in
                Section {
                    ForEach(group.records, id: \.gid) { record in
                        let local = OfflineGallery.isImported(gid: record.gid, token: record.token)
                        let gallery = record.toGalleryInfo()
                        Group {
                            if local {
                                Button { resumeReading(record) } label: {
                                    historyRow(record, gallery: gallery, local: true, showsUploader: false, tagTap: tagTap)
                                }
                                .buttonStyle(.plain)
                            } else {
                                ZStack {
                                    NavigationLink(value: WorkspaceGalleryDestination(gallery: gallery, origin: origin,
                                        route: route, extra: searchText, filters: filters)) { EmptyView() }
                                        .opacity(0)
                                    historyRow(record, gallery: gallery, local: false, showsUploader: false, tagTap: tagTap)
                                }
                            }
                        }
                        .overlay(alignment: .bottom) { EhHairline() }
                        #if os(iOS)
                        .modifier(LibraryReflowSample(gid: record.gid, wide: false, position: reflowPosition))
                        .id(record.gid)
                        #endif
                        .contextMenu { historyActions(record, gallery: gallery, local: local) }
                    }
                    .onDelete { indices in
                        for index in indices { vm.deleteByGid(group.records[index].gid) }
                    }
                } header: {
                    Text(group.title).ehSectionHeader()
                }
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("history-compact-list")
        #if os(iOS)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            reflowPosition.setViewport($0, wide: false)
        }
        .ehWorkspaceFastScroll(.history, enabled: records.count > 1)
        #endif
    }

    #if os(iOS)
    private func wideHistoryCard(_ record: HistoryRecord, destination: WorkspaceGalleryDestination,
                                 tagTap: ((String) -> Void)?) -> some View {
        let local = OfflineGallery.isImported(gid: record.gid, token: record.token)
        let gallery = destination.gallery
        return historyRow(record, gallery: gallery, local: local, showsUploader: true, tagTap: tagTap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EhColor.card, in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.cardStroke).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .onTapGesture { openWideRecord(record, destination: destination, local: local) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("history-card-\(record.gid)")
            .accessibilityAction(named: Text(local ? "阅读" : "查看详情")) {
                openWideRecord(record, destination: destination, local: local)
            }
            .contextMenu { historyActions(record, gallery: gallery, local: local) }
            .background {
                HistoryCardDismissGesture { vm.deleteByGid(record.gid) }
                    .allowsHitTesting(false)
            }
    }

    private func openWideRecord(_ record: HistoryRecord, destination: WorkspaceGalleryDestination, local: Bool) {
        if local { resumeReading(record) }
        else { wideDestination = destination }
    }
    #endif

    private func historyRow(_ record: HistoryRecord, gallery: GalleryInfo, local: Bool,
                            showsUploader: Bool, tagTap: ((String) -> Void)?) -> some View {
        EhGalleryRow(gallery: gallery,
                     subtitleOverride: local ? "本地图片 · \(formattedTime(record.date))"
                        : showsUploader ? nil : formattedTime(record.date),
                     accessory: local ? nil : AnyView(EhRowActionButton(symbol: "play.fill") {
                        resumeReading(record)
                     }
                     .accessibilityLabel("继续阅读")
                     .accessibilityIdentifier("history-resume-\(record.gid)")),
                     onTagTap: tagTap)
    }

    @ViewBuilder
    private func historyActions(_ record: HistoryRecord, gallery: GalleryInfo, local: Bool) -> some View {
        if !local {
            Button {
                downloadSetup?(DownloadSetupRequest(galleries: [gallery]) { quality, _ in
                    Task { await GalleryActionService.shared.startDownload(gallery: gallery, quality: quality) }
                })
            } label: {
                Label("下载", systemImage: "arrow.down.circle")
            }
            Button {
                Task {
                    if await GalleryActionService.shared.quickFavorite(gallery: gallery) == .needsPicker {
                        pendingFavorite = gallery
                    }
                }
            } label: {
                Label("收藏", systemImage: "heart")
            }
            Divider()
        }
        Button(role: .destructive) { vm.deleteByGid(record.gid) } label: {
            Label(local ? "删除阅读记录" : "删除", systemImage: "trash")
        }
    }

    private func resumeReading(_ record: HistoryRecord) {
        resumeItem = ReaderLaunchItem(
            gid: record.gid, token: record.token, pages: record.pages, previewSet: nil,
            initialPage: UserDefaults.standard.object(forKey: "reading_progress_\(record.gid)") as? Int
        )
    }

    /// 0...1 的阅读进度；没读过或页数未知则不显示
    private func readProgress(for record: HistoryRecord) -> Double? {
        guard record.pages > 0,
              let index = UserDefaults.standard.object(
                forKey: "reading_progress_\(record.gid)"
              ) as? Int, index > 0 else { return nil }
        return Double(index + 1) / Double(record.pages)
    }

    private func formattedTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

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
    var showClearConfirm = false

    private var queryEditor = WorkspaceQueryEditor("")
    var searchText: String { queryEditor.applied }

    /// History is intentionally live: changes are applied immediately, unlike
    /// in the staged Favorites and Downloads editors.
    func applyLiveQuery(_ query: String) { queryEditor.apply(query) }

    func visibleRecords(in workspaceRoute: TagWorkspaceRoute?) -> [HistoryRecord] {
        if let workspaceRoute {
            let candidates = records.map { record -> GalleryInfo in
                var gallery = record.toGalleryInfo()
                if let detail = GalleryCache.shared.getDetail(gid: gallery.gid), !detail.tags.isEmpty {
                    gallery.simpleTags = detail.tags.flatMap { group in
                        group.tags.map { "\(group.groupName):\($0)" }
                    }
                }
                return gallery
            }
            let route = workspaceRoute.retargeted(to: .history, candidates: candidates)
            let gids = Set(route.localList(extra: searchText, filters: route.origin.filters).galleries.map(\.gid))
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

    func loadHistory() {
        do {
            records = try EhDatabase.shared.getAllHistory(limit: AppSettings.shared.historyInfoSize)
        } catch {
            debugLog("Failed to load history: \(error)")
        }
    }

    func delete(at offsets: IndexSet) {
        for index in offsets {
            let record = records[index]
            do {
                try EhDatabase.shared.deleteHistory(gid: record.gid)
            } catch {
                debugLog("Failed to delete history: \(error)")
            }
        }
        records.remove(atOffsets: offsets)
    }

    func deleteByGid(_ gid: Int64) {
        do {
            try EhDatabase.shared.deleteHistory(gid: gid)
            records.removeAll { $0.gid == gid }
        } catch {
            debugLog("Failed to delete history: \(error)")
        }
    }

    func clearAll() {
        do {
            try EhDatabase.shared.clearHistory()
            records.removeAll()
        } catch {
            debugLog("Failed to clear history: \(error)")
        }
    }

    func addRecord(_ gallery: GalleryInfo) {
        var record = HistoryRecord(
            gid: gallery.gid, token: gallery.token,
            title: gallery.bestTitle, category: gallery.category.rawValue,
            pages: gallery.pages, mode: 0, date: Date()
        )
        record.titleJpn = gallery.titleJpn
        record.thumb = gallery.thumb
        record.uploader = gallery.uploader
        record.rating = gallery.rating
        do {
            try EhDatabase.shared.insertHistory(record)
            // 重新加载以保持顺序
            loadHistory()
        } catch {
            debugLog("Failed to add history: \(error)")
        }
    }
}

#Preview {
    HistoryView()
}
