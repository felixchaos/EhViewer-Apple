//
//  TopListScene.swift
//  ehviewer apple
//
//  Android EhTopListScene (ui/scene/topList/EhTopListScene.kt, scene_gallery_top_list.xml):
//  the drawer's 排行榜. It loads toplist.php once; `top_list_spinner` picks one of the seven
//  lists (画廊 / 上传 / 标签 / Hentai@Home / EH订阅 / 整理 / 等级&审核 排行榜) and the page shows
//  its four periods, 昨天 first, each a table of entries (EhTopListAdapter).
//

import SwiftUI
import EhModels
import EhAPI

/// The four periods of a top list, in EhTopListAdapter's order, with the `tl` each one's
/// gallery list uses (EhTopListAdapter.urlFollow).
enum TopListPeriod: Int, CaseIterable {
    case yesterday, pastMonth, pastYear, allTime

    var tl: Int {
        switch self {
        case .yesterday: 15
        case .pastMonth: 13
        case .pastYear: 12
        case .allTime: 11
        }
    }

    var title: String {
        switch self {
        case .yesterday: "昨天"
        case .pastMonth: "过去一个月"
        case .pastYear: "过去一年"
        case .allTime: "有史以来"
        }
    }

    /// TopListInfo.get(index).
    func items(in category: TopListCategory) -> [TopListItem] {
        switch self {
        case .yesterday: category.yesterday
        case .pastMonth: category.pastMonth
        case .pastYear: category.pastYear
        case .allTime: category.allTime
        }
    }
}

/// Where an entry or a period title leads.
enum TopListDestination: Hashable {
    /// The gallery top list of one period (ListUrlBuilder.MODE_TOP_LIST, `tl=N`).
    case list(period: Int)
    /// An entry that is not a gallery link: its text as a keyword, or an uploader for every
    /// list but the gallery one.
    case search(GalleryBrowseSearch, title: String)
    case link(GallerySearchLink)

    /// EhTopListAdapterView.onItemClick.
    static func entry(_ item: TopListItem, listIndex: Int) -> TopListDestination {
        if let href = item.href, let link = GallerySearchLink(href) { return .link(link) }
        let filters: GalleryListRequest.Filters = listIndex == 0
            ? .init() : .init(mode: .uploader, cacheMode: SearchMode.uploader.rawValue)
        return .search(GalleryBrowseSearch(query: item.text, applying: filters), title: item.text)
    }
}

struct TopListScene: View {
    /// top_list_type, the spinner's entries.
    static let listTitles = ["画廊 排行榜", "上传 排行榜", "标签 排行榜", "Hentai@Home 排行榜",
                             "EH订阅 排行榜", "整理 排行榜", "等级&审核 排行榜"]

    @State private var detail: TopListDetail?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var listIndex = 0
    /// getRandomColor: one colour per row position, kept while a list is shown.
    @State private var colors: [Color] = TopListScene.randomColors()
    @State private var pushed: TopListDestination?
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif

    var body: some View {
        Group {
            if let detail {
                content(detail)
            } else if let failure {
                // Android keeps its progress view after a failure; the readable error and a
                // retry tap are ContentLayout's error tip.
                EhTip(text: failure) {
                    self.failure = nil
                    attempt += 1
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在加载…")
            }
        }
        .background(EhColor.windowBackground)
        .task(id: attempt) { await load() }
        .onChange(of: listIndex) { _, _ in colors = Self.randomColors() }
        .ehStackDestination(item: $pushed) { destination in
            Self.page(for: destination)
        }
    }

    private func content(_ detail: TopListDetail) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if detail.lists.indices.contains(listIndex) {
                        let category = detail.lists[listIndex]
                        ForEach(TopListPeriod.allCases, id: \.self) { period in
                            section(period, items: period.items(in: category))
                        }
                    }
                }
                // top_list_scrollview_margin_top: the list starts under the spinner bar.
                .padding(.top, 74)
            }
            .accessibilityIdentifier("top-list-scene")
            spinnerBar
        }
    }

    /// top_list_spinner: a 50dp `toolbarColor` bar 12dp in from the top and sides, elevated
    /// 3dp; a `spinnerMode="dialog"` Spinner without a prompt, its entry centred.
    private var spinnerBar: some View {
        EhSpinner(options: Self.listTitles.indices.map { (value: $0, title: Self.listTitles[$0]) },
                  selection: $listIndex, identifier: "top-list-type", opensDialog: true)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                Rectangle()
                    .fill(EhColor.toolbar)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1.5)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
    }

    /// gallery_top_list_table_item.xml: the period (TopListTitle, 20sp), underlined and
    /// tappable on the gallery list only, then its entries.
    private func section(_ period: TopListPeriod, items: [TopListItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if listIndex == 0 {
                    Button { open(.list(period: period.tl)) } label: {
                        Text(period.title).underline()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("top-list-period-\(period.tl)")
                } else {
                    Text(period.title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .font(.system(size: 20))
            .foregroundStyle(EhColor.textPrimary)
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            ForEach(items.indices, id: \.self) { index in
                entry(items[index], index: index, period: period)
            }
        }
    }

    /// gallery_top_list_item.xml: 24dp side padding and 7dp below the row; the entry (TopListItem,
    /// 18sp secondary text, 12/4dp padding) 8dp inside it on a random translucent colour.
    private func entry(_ item: TopListItem, index: Int, period: TopListPeriod) -> some View {
        Button { open(.entry(item, listIndex: listIndex)) } label: {
            Text(item.text)
                .font(.system(size: 18))
                .foregroundStyle(EhColor.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(colors[index % colors.count], in: RoundedRectangle(cornerRadius: 8 / 3))
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .padding(.bottom, 7)
        .accessibilityIdentifier("top-list-entry-\(period.tl)-\(index)")
    }

    private func open(_ destination: TopListDestination) {
        #if os(iOS)
        if let sceneNavigation {
            sceneNavigation.open(EhScenePage(kind: "list") { AnyView(Self.page(for: destination)) })
            return
        }
        #endif
        pushed = destination
    }

    @ViewBuilder
    private static func page(for destination: TopListDestination) -> some View {
        switch destination {
        case .list(let period):
            GalleryListView(mode: .toplist(period: period), isPushed: true)
        case .search(let search, let title):
            GalleryListView(detailSearch: search, title: title)
        case .link(let link):
            GallerySearchLinkPage(link: link, destination: { WorkspaceGalleryDestination(gallery: $0) })
        }
    }

    private static func randomColors() -> [Color] {
        (0..<10).map { _ in
            Color(.sRGB, red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1),
                  opacity: 160.0 / 255.0)
        }
    }

    private func load() async {
        guard detail == nil else { return }
        do {
            let result: TopListDetail
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.enabled {
                result = try await EhOfflineUIFixture.topListDetail()
            } else {
                result = try await EhAPI.shared.getTopList(url: EhURL.topListUrl())
            }
            #else
            result = try await EhAPI.shared.getTopList(url: EhURL.topListUrl())
            #endif
            detail = result
        } catch {
            guard !(error is CancellationError) else { return }
            failure = EhError.localizedMessage(for: error)
        }
    }
}
