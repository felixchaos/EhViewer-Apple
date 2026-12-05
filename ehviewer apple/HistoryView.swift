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
    @Environment(\.ehDownloadSetupNavigation) private var downloadSetup
    #if os(iOS)
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    @Environment(\.galleryViewportSize) private var viewport
    @State private var paneWidth: CGFloat = 0
    @State private var gridAnchor: Int64?
    @State private var reflowPosition = HistoryReflowPosition()
    @State private var pendingReflow: HistoryReflowPosition.Restoration?
    @State private var wideDestination: WorkspaceGalleryDestination?
    #endif
    private let workspaceRoute: TagWorkspaceRoute?
    @State private var vm = HistoryViewModel()
    @State private var searchText = ""
    /// 搜索以按钮形态存在，点开才展开输入框——设计稿的默认状态没有搜索栏
    @State private var isSearching = false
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
        // 阅读器/详情页写入历史后要跟着变——此前切回历史页还是旧的
        .onReceive(NotificationCenter.default.publisher(for: .galleryHistoryChanged)) { _ in
            vm.loadHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .galleryFavoriteChanged)) { _ in
            vm.loadHistory()
        }
    }

    private var historyInnerContent: some View {
        let records = filteredRecords
        return VStack(spacing: 0) {
            // 紧凑页头：标题与动作同一行。系统大标题会先留一条空导航栏带
            // 再放标题，两处加起来白白吃掉近百点垂直空间。
            EhPageHeader(title: "阅读历史") {
                EhSearchToggleButton(isActive: $isSearching)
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
            // 去掉 .searchable：iOS 26 把搜索栏放在屏幕**底部**，
            // 于是它和浮起导航条重叠，键盘弹出后也没有收起的落点。
            .ehPageSearch(isActive: $isSearching, text: $searchText, placeholder: "搜索历史")
            .ehCompactHeader()
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                let wasWide = paneWidth >= 600
                let isWide = width >= 600
                if paneWidth > 0, wasWide != isWide {
                    pendingReflow = reflowPosition.restore(fromWide: wasWide, records: records)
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

    private var filteredRecords: [HistoryRecord] {
        if let workspaceRoute {
            let candidates = vm.records.map { record -> GalleryInfo in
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
            return vm.records.filter { gids.contains($0.gid) }
        }
        if searchText.isEmpty {
            return vm.records
        }
        let q = searchText.lowercased()
        return vm.records.filter {
            $0.title.lowercased().contains(q) ||
            ($0.titleJpn?.lowercased().contains(q) ?? false) ||
            ($0.uploader?.lowercased().contains(q) ?? false)
        }
    }

    /// 按「今天 / 昨天 / 更早」分组。
    ///
    /// 历史页去掉了搜索框（见 body 处的说明），检索改由时间分组承担——
    /// 找一本刚看过的书，「今天」这一段比在搜索框里回忆标题快。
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
                                        .modifier(HistoryReflowSample(gid: record.gid, wide: true, position: reflowPosition))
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
                        .modifier(HistoryReflowSample(gid: record.gid, wide: false, position: reflowPosition))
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
/// Plain storage: row geometry never invalidates the SwiftUI page while it scrolls.
private final class HistoryReflowPosition {
    struct Restoration {
        let id = UUID()
        let gid: Int64
        let anchor: UnitPoint
    }

    private struct GeometrySnapshot {
        let viewport: CGRect
        let frames: [Int64: CGRect]
    }

    private var framesByLayout: [Bool: [Int64: CGRect]] = [:]
    private var viewportByLayout: [Bool: CGRect] = [:]
    private var snapshotsBeforeResize: [Bool: GeometrySnapshot] = [:]
    private var lastResize: [Bool: TimeInterval] = [:]
    private var lastRestoredByLayout: [Bool: Restoration] = [:]
    private let resizeWindow: TimeInterval = 0.5

    func setViewport(_ frame: CGRect, wide: Bool) {
        guard frame.height > 0, frame.width > 0,
              (frame.width >= 600) == wide else { return }
        if let old = viewportByLayout[wide], abs(frame.width - old.width) >= 1 {
            let now = ProcessInfo.processInfo.systemUptime
            if now - (lastResize[wide] ?? -.infinity) > resizeWindow {
                snapshotsBeforeResize[wide] = GeometrySnapshot(viewport: old,
                    frames: framesByLayout[wide, default: [:]])
            }
            lastResize[wide] = now
        }
        viewportByLayout[wide] = frame
    }

    func update(_ frame: CGRect?, for gid: Int64, wide: Bool) {
        framesByLayout[wide, default: [:]][gid] = frame
    }

    func restore(fromWide: Bool, records: [HistoryRecord]) -> Restoration? {
        // SwiftUI animates through intermediate widths before switching
        // between List and grid. Prefer geometry from before that animation.
        let now = ProcessInfo.processInfo.systemUptime
        let resizing = now - (lastResize[fromWide] ?? -.infinity) <= resizeWindow
        let snapshot = resizing ? snapshotsBeforeResize[fromWide] : nil
        let viewport = snapshot?.viewport ?? viewportByLayout[fromWide] ?? .zero
        let frames = snapshot?.frames ?? framesByLayout[fromWide, default: [:]]
        defer {
            snapshotsBeforeResize[fromWide] = nil
            lastResize[fromWide] = nil
        }
        let visible = records.compactMap { record -> (Int64, CGRect)? in
            guard let rect = frames[record.gid], rect.intersection(viewport).height > 4 else { return nil }
            return (record.gid, rect)
        }
        let request: Restoration
        if let last = records.last?.gid, let tail = frames[last],
           tail.minY < viewport.maxY + tail.height, tail.maxY > viewport.minY,
           visible.first?.0 != records.first?.gid {
            // During rotation the outgoing viewport can shrink before the
            // layout switches. Keep its tail when it was within one row.
            request = Restoration(gid: last, anchor: .bottom)
        } else if let first = records.first?.gid, visible.first?.0 == first {
            request = Restoration(gid: first, anchor: .top)
        } else if let center = visible.min(by: {
            abs($0.1.midY - viewport.midY) < abs($1.1.midY - viewport.midY)
        })?.0 {
            request = Restoration(gid: center, anchor: .center)
        } else if let previous = lastRestoredByLayout[fromWide],
                  records.contains(where: { $0.gid == previous.gid }) {
            request = Restoration(gid: previous.gid, anchor: previous.anchor)
        } else {
            return nil
        }
        lastRestoredByLayout[!fromWide] = request
        return request
    }
}

private struct HistoryReflowSample: ViewModifier {
    let gid: Int64
    let wide: Bool
    let position: HistoryReflowPosition

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            position.update(frame, for: gid, wide: wide)
        }
        .onDisappear { position.update(nil, for: gid, wide: wide) }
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
    var showClearConfirm = false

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
