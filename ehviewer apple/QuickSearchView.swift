//
//  QuickSearchView.swift
//  ehviewer apple
//
//  快速搜索管理视图
//

import SwiftUI
import EhModels
import EhAPI
import EhDatabase
import EhSettings

struct QuickSearchView: View {
    @State private var vm = QuickSearchViewModel()
    @State private var showAddSheet = false
    @Binding var selectedSearch: QuickSearchRecord?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if vm.searches.isEmpty {
                    ContentUnavailableView("暂无快速搜索",
                        systemImage: "magnifyingglass",
                        description: Text("可从右上角新增快速搜索"))
                } else {
                    searchList
                }
            }
            .navigationTitle("快速搜索")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddQuickSearchSheet(vm: vm)
            }
        }
        .task {
            vm.loadSearches()
        }
    }

    private var searchList: some View {
        List {
            ForEach(vm.searches, id: \.id) { search in
                Button {
                    selectedSearch = search
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(search.name ?? Self.translateKeyword(search.keyword) ?? "未命名")
                                .font(.body)
                                .foregroundStyle(.primary)

                            if let scope = BrowseQuickSearchSnapshot.scopeTitle(search) {
                                Text(scope).font(.caption).foregroundStyle(.secondary)
                            }

                            if let keyword = search.keyword, !keyword.isEmpty {
                                Text(keyword)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { indexSet in
                vm.delete(at: indexSet)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
    }

    /// 将搜索关键词中的英文标签翻译为中文
    /// 例: `f:"big breasts$"` → `女性:巨乳`
    static func translateKeyword(_ keyword: String?) -> String? {
        guard let keyword = keyword, !keyword.isEmpty else { return nil }
        let db = EhTagDatabase.shared
        guard db.isLoaded else { return keyword }

        // 将搜索词拆分为独立的标签/词，逐个翻译后重组
        // 搜索词格式: `f:"big breasts$"` 或 `artist:name` 或纯文本
        var result: [String] = []
        var remaining = keyword.trimmingCharacters(in: .whitespaces)

        while !remaining.isEmpty {
            remaining = remaining.trimmingCharacters(in: .init(charactersIn: " "))
            guard !remaining.isEmpty else { break }

            // 尝试匹配 prefix:"tag$" 或 prefix:tag 或 "tag$" 或纯词
            let translated = extractAndTranslateNextToken(&remaining, db: db)
            result.append(translated)
        }

        let joined = result.joined(separator: " ")
        return joined.isEmpty ? keyword : joined
    }

    /// 从搜索字符串开头提取并翻译一个标签
    private static func extractAndTranslateNextToken(_ text: inout String, db: EhTagDatabase) -> String {
        // 查找 namespace 前缀 (f:, m:, a:, ... 或 female:, male:, ...)
        var prefix = ""
        var namespace = ""
        if let colonIdx = text.firstIndex(of: ":"), colonIdx < text.index(text.startIndex, offsetBy: min(15, text.count)) {
            let prefixPart = String(text[..<colonIdx])
            // 检查是否是有效的命名空间前缀
            let shortPrefix = prefixPart + ":"
            if EhTagDatabase.prefixToNamespace[shortPrefix] != nil {
                prefix = shortPrefix
                namespace = EhTagDatabase.prefixToNamespace[shortPrefix] ?? ""
                text = String(text[text.index(after: colonIdx)...])
            } else if EhTagDatabase.namespaceToPrefix[prefixPart] != nil {
                namespace = prefixPart
                prefix = EhTagDatabase.namespaceToPrefix[prefixPart] ?? ""
                text = String(text[text.index(after: colonIdx)...])
            }
        }

        // 提取标签内容
        var tag: String
        if text.hasPrefix("\"") {
            // 带引号: 提取到匹配的 " 或 $"
            text.removeFirst() // 移除开头的 "
            if let endQuoteIdx = text.firstIndex(of: "\"") {
                tag = String(text[..<endQuoteIdx])
                text = String(text[text.index(after: endQuoteIdx)...])
            } else {
                tag = text
                text = ""
            }
        } else {
            // 无引号: 取到下一个空格
            if let spaceIdx = text.firstIndex(of: " ") {
                tag = String(text[..<spaceIdx])
                text = String(text[spaceIdx...])
            } else {
                tag = text
                text = ""
            }
        }

        // 清理标签: 去掉尾部 $
        tag = tag.trimmingCharacters(in: .init(charactersIn: "$"))

        guard !tag.isEmpty else { return prefix.isEmpty ? "" : prefix }

        // 尝试翻译
        let lookupKey = namespace.isEmpty ? tag : "\(namespace):\(tag)"
        if let translation = db.getTranslation(lookupKey) {
            // 翻译命名空间前缀
            let nsDisplay = translateNamespace(namespace)
            if nsDisplay.isEmpty {
                return translation
            }
            return "\(nsDisplay):\(translation)"
        }

        // 无翻译: 返回原始内容
        if prefix.isEmpty {
            return tag
        }
        return "\(prefix)\(tag)"
    }

    /// 翻译命名空间为中文
    private static func translateNamespace(_ namespace: String) -> String {
        switch namespace {
        case "female": return "女性"
        case "male": return "男性"
        case "artist": return "艺术家"
        case "cosplayer": return "Coser"
        case "character": return "角色"
        case "group": return "团体"
        case "language": return "语言"
        case "misc", "": return ""
        case "mixed": return "混合"
        case "other": return "其他"
        case "parody": return "原作"
        case "reclass": return "重分类"
        case "rows": return "行名"
        default: return namespace
        }
    }
}

// MARK: - Quick Search Drawer Content (对齐 Android QuickSearchScene / drawer_list.xml)

struct QuickSearchDrawerContent: View {
    @State private var vm = QuickSearchViewModel()
    @State private var pendingDeletion: [QuickSearchRecord] = []
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    #endif
    @Binding var selectedSearch: QuickSearchRecord?
    let currentSearch: QuickSearchRecord?
    let onDismiss: () -> Void
    var onSubscriptions: (() -> Void)? = nil

    private var isManaging: Bool {
        #if os(iOS)
        editMode.isEditing
        #else
        false
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题栏 (对齐 Android drawer header)
            HStack(spacing: EhSpacing.meta) {
                if let onSubscriptions {
                    GalleryDrawerPageTitle("快速搜索", destination: "订阅标签", id: "gallery-right-quick-search",
                                           action: onSubscriptions)
                } else {
                    Text("快速搜索")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(EhColor.label)
                }
                Spacer()
                #if os(iOS)
                if !vm.searches.isEmpty {
                    Button(editMode.isEditing ? "完成" : "管理") {
                        editMode = editMode.isEditing ? .inactive : .active
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("quick-search-manage")
                }
                #endif
                // The drawer saves the applied request, not an unsubmitted edit.
                Button {
                    guard let currentSearch else { return }
                    if vm.addSearch(currentSearch) {
                        Haptics.success()
                    } else {
                        EhToast.failure("快速搜索保存失败")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(
                            currentSearch == nil ? EhColor.tertiaryLabel : EhColor.onAccentFill
                        )
                        .frame(width: 30, height: 30)
                        .background {
                            Circle().fill(
                                currentSearch == nil ? EhColor.fill : EhColor.accentFill
                            )
                        }
                }
                .buttonStyle(.plain)
                .disabled(currentSearch == nil)
                .accessibilityLabel("保存当前搜索")
                .accessibilityIdentifier("quick-search-save-current")
            }
            .padding(.horizontal, EhSpacing.page)
            .padding(.top, 14)
            .padding(.bottom, 10)

            EhHairline(inset: EhSpacing.page)

            // 搜索词列表
            if vm.searches.isEmpty {
                EhStateView(kind: .empty(
                    symbol: "bookmark",
                    title: "无快速搜索",
                    message: currentSearch == nil
                        ? "执行搜索后可保存搜索条件"
                        : "使用右上角的添加按钮保存当前搜索条件"
                ))
            } else {
                List {
                    ForEach(vm.searches, id: \.id) { search in
                        let title = search.name ?? QuickSearchView.translateKeyword(search.keyword) ?? "未命名"
                        HStack(spacing: 8) {
                            Button {
                                guard !isManaging else { return }
                                selectedSearch = search
                                onDismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(title)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                    if let scope = BrowseQuickSearchSnapshot.scopeTitle(search) {
                                        Text(scope).font(.caption).foregroundStyle(EhColor.secondaryLabel)
                                    }
                                    if let keyword = search.keyword, !keyword.isEmpty, search.name != nil {
                                        Text(QuickSearchView.translateKeyword(keyword) ?? keyword)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if isManaging {
                                Button(role: .destructive) {
                                    pendingDeletion = [search]
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: 36, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除 \(title)")
                            }
                        }
                    }
                    .onMove { from, to in
                        if !vm.move(from: from, to: to) {
                            EhToast.failure("未能保存排序")
                        }
                    }
                    #if os(macOS)
                    .onDelete { offsets in
                        pendingDeletion = offsets.compactMap { vm.searches.indices.contains($0) ? vm.searches[$0] : nil }
                    }
                    #endif
                }
                #if os(iOS)
                .environment(\.editMode, $editMode)
                #endif
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        // 抽屉底色与 App 一致，并给左边缘一条细线把它与内容区分开。
        // 此前用的是系统默认底色，深浅模式下都和主界面对不上，
        // 看起来像贴上去的另一个 App 的浮窗。
        .background(EhColor.background)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(EhColor.hairline)
                .frame(width: 0.5)
                .ignoresSafeArea()
        }
        .task { vm.loadSearches() }
        .alert("删除快速搜索？", isPresented: Binding(
            get: { !pendingDeletion.isEmpty },
            set: { if !$0 { pendingDeletion = [] } }
        ), presenting: pendingDeletion) { records in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if !vm.delete(records) { EhToast.failure("未能删除快速搜索") }
                #if os(iOS)
                if vm.searches.isEmpty { editMode = .inactive }
                #endif
            }
        } message: { records in
            if records.count == 1, let record = records.first {
                Text(record.name ?? record.keyword ?? "未命名")
            } else {
                Text("将删除 \(records.count) 项已保存的搜索。")
            }
        }
    }
}

struct GalleryRightDrawerPages: View {
    private enum Page: Hashable { case quickSearch, subscriptions }

    let allowsSubscriptions: Bool
    @Binding var selectedSearch: QuickSearchRecord?
    let currentSearch: QuickSearchRecord?
    let onTag: (String) -> Void
    let onDismiss: () -> Void

    @State private var page: Page = .quickSearch
    @State private var tags: [UserTag]?
    @State private var errorMessage: String?
    @State private var retry = 0
    private var site: EhSite { AppSettings.shared.gallerySite }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: onDismiss) {
                    Label("关闭右侧抽屉", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-right-drawer-close")
            }
            if allowsSubscriptions {
                #if os(iOS)
                TabView(selection: $page) {
                    quickSearch.tag(Page.quickSearch)
                    subscriptions.tag(Page.subscriptions)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                #else
                if page == .quickSearch { quickSearch } else { subscriptions }
                #endif
            } else {
                quickSearch
            }
        }
        .background(EhColor.background)
        .task(id: LoadKey(page: page, site: site, retry: retry)) {
            guard page == .subscriptions, tags == nil else { return }
            await loadTags()
        }
        .onChange(of: site) { _, _ in
            tags = nil
            errorMessage = nil
            retry += 1
        }
    }

    private struct LoadKey: Hashable {
        let page: Page
        let site: EhSite
        let retry: Int
    }

    private var quickSearch: some View {
        QuickSearchDrawerContent(selectedSearch: $selectedSearch, currentSearch: currentSearch,
                                 onDismiss: onDismiss,
                                 onSubscriptions: allowsSubscriptions ? { switchTo(.subscriptions) } : nil)
    }

    private var subscriptions: some View {
        VStack(spacing: 0) {
            HStack {
                GalleryDrawerPageTitle("订阅标签", destination: "快速搜索", id: "gallery-right-subscriptions") {
                    switchTo(.quickSearch)
                }
                Spacer()
            }
            .padding(.horizontal, EhSpacing.page)
            .padding(.top, 14)
            .padding(.bottom, 10)
            EhHairline(inset: EhSpacing.page)
            if let errorMessage {
                EhStateView(kind: .error(title: "无法加载订阅标签",
                                        message: errorMessage),
                            primaryAction: ("重试", { retry += 1 }))
            } else if let tags {
                if tags.isEmpty {
                    EhStateView(kind: .empty(symbol: "tag", title: "无订阅标签", message: ""))
                } else {
                    List(tags) { tag in
                        Button {
                            onTag(tag.tagName)
                        } label: {
                            HStack(spacing: EhSpacing.row) {
                                Image(systemName: tag.watched ? "eye" : (tag.hidden ? "eye.slash" : "tag"))
                                    .frame(width: 24)
                                    .opacity(tag.watched || tag.hidden ? 1 : 0)
                                    .accessibilityHidden(true)
                                Text(EhTagDatabase.shared.getTranslation(tag.tagName) ?? tag.tagName)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gallery-right-tag-\(tag.userTagId)")
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            } else {
                ProgressView("正在加载订阅标签")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(EhColor.background)
    }

    private func switchTo(_ page: Page) {
        withAnimation(.easeInOut(duration: 0.24)) { self.page = page }
    }

    private func loadTags() async {
        errorMessage = nil
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            tags = [.init(userTagId: "offline", tagName: "artist:drawer fixture", watched: true)]
            return
        }
        #endif
        do {
            let result = try await EhAPI.shared.getWatchedList(url: EhURL.myTagsUrl(for: site))
            guard !Task.isCancelled else { return }
            tags = result.userTags
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = EhError.localizedMessage(for: error)
        }
    }
}

private struct GalleryDrawerPageTitle: View {
    let title: String
    let destination: String
    let id: String
    let action: () -> Void

    init(_ title: String, destination: String, id: String, action: @escaping () -> Void) {
        self.title = title
        self.destination = destination
        self.id = id
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(EhColor.label)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("切换到\(destination)")
        .accessibilityIdentifier(id)
    }
}

// MARK: - Add Quick Search Sheet

struct AddQuickSearchSheet: View {
    @Bindable var vm: QuickSearchViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var keyword = ""
    @State private var minRating = 0
    @State private var selectedCategories: Set<EhCategory> = []

    private let allCategories: [EhCategory] = [
        .doujinshi, .manga, .artistCG, .gameCG, .western,
        .nonH, .imageSet, .cosplay, .asianPorn, .misc
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("名称 (可选)", text: $name)
                    TextField("搜索关键词", text: $keyword)
                }

                Section("最低评分") {
                    Picker("最低评分", selection: $minRating) {
                        Text("不限").tag(0)
                        ForEach(2...5, id: \.self) { rating in
                            HStack {
                                ForEach(0..<rating, id: \.self) { _ in
                                    Image(systemName: "star.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                            .tag(rating)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("分类筛选") {
                    ForEach(allCategories, id: \.rawValue) { category in
                        Toggle(category.name, isOn: Binding(
                            get: { selectedCategories.contains(category) },
                            set: { isOn in
                                if isOn {
                                    selectedCategories.insert(category)
                                } else {
                                    selectedCategories.remove(category)
                                }
                            }
                        ))
                    }
                }
            }
            .navigationTitle("添加快速搜索")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if save() {
                            dismiss()
                        } else {
                            EhToast.failure("快速搜索保存失败")
                        }
                    }
                    .disabled(keyword.isEmpty)
                }
            }
        }
    }

    private func save() -> Bool {
        let categoryMask = selectedCategories.reduce(0) { $0 | $1.rawValue }
        var record = QuickSearchRecord(
            name: name.isEmpty ? nil : name,
            mode: 0,
            category: categoryMask,
            keyword: keyword
        )
        record.minRating = GalleryBrowseSearch.validMinimumRating(minRating) ?? 0
        return vm.addSearch(record)
    }
}

// MARK: - ViewModel

@Observable
class QuickSearchViewModel {
    var searches: [QuickSearchRecord] = []

    func loadSearches() {
        do {
            searches = try EhDatabase.shared.getAllQuickSearches()
        } catch {
            debugLog("Failed to load quick searches: \(error)")
        }
    }

    @discardableResult
    func addSearch(_ record: QuickSearchRecord) -> Bool {
        let database = EhDatabase.shared
        guard !database.isDegraded else { return false }
        do {
            try database.insertQuickSearch(record)
            loadSearches()
            return true
        } catch {
            debugLog("Failed to add quick search: \(error)")
            return false
        }
    }

    func move(from offsets: IndexSet, to destination: Int) -> Bool {
        let database = EhDatabase.shared
        let previous = searches.compactMap(\.id)
        guard !database.isDegraded, previous.count == searches.count,
              offsets.allSatisfy(searches.indices.contains),
              (0...searches.count).contains(destination) else { return false }
        var reordered = previous
        reordered.move(fromOffsets: offsets, toOffset: destination)
        do {
            try database.reorderQuickSearches(from: previous, to: reordered)
            loadSearches()
            return true
        } catch {
            debugLog("Failed to reorder quick searches: \(error)")
            loadSearches()
            return false
        }
    }

    func delete(at offsets: IndexSet) {
        let records = offsets.compactMap { searches.indices.contains($0) ? searches[$0] : nil }
        if !delete(records) { EhToast.failure("未能删除快速搜索") }
    }

    func delete(_ records: [QuickSearchRecord]) -> Bool {
        let database = EhDatabase.shared
        guard !database.isDegraded else { return false }
        do {
            try database.deleteQuickSearches(ids: records.compactMap(\.id))
            loadSearches()
            return true
        } catch {
            debugLog("Failed to delete quick searches: \(error)")
            loadSearches()
            return false
        }
    }
}

#Preview {
    QuickSearchView(selectedSearch: .constant(nil))
}
