//
//  QuickSearchView.swift
//  ehviewer apple
//
//  快速搜索管理视图
//

import SwiftUI
import EhModels
import EhDatabase
import EhSettings

private enum QuickSearchTitle {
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
    private let catalog = SavedSearchCatalog.shared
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
        let shown = catalog.records
        return VStack(spacing: 0) {
            // bookmarks_draw.xml: a Toolbar with the bookmarks logo, 书签栏, and the
            // drawer_gallery_list menu (+ always, settings) (BookmarksDraw.java:107-123).
            EhDrawerToolbar(title: "书签栏", logo: "ic_baseline_bookmarks_24",
                            titleSwitch: EhDrawerToolbarSwitch(identifier: "gallery-right-quick-search",
                                                               destination: "订阅", action: onSubscriptions)) {
                // The drawer saves the applied request, not an unsubmitted edit.
                Button {
                    guard let currentSearch else { return }
                    do {
                        try catalog.save(currentSearch)
                        Haptics.success()
                    } catch {
                        EhToast.failure("快速搜索保存失败")
                    }
                } label: { EhDrawableIcon("v_plus_dark_x24") }
                .disabled(currentSearch == nil)
                .accessibilityLabel("保存当前搜索")
                .accessibilityIdentifier("quick-search-save-current")
                // Android's settings item opens QuickSearchScene to delete and reorder;
                // here the drawer list itself enters that editing state.
                #if os(iOS)
                Button {
                    editMode = editMode.isEditing ? .inactive : .active
                } label: { EhDrawableIcon("v_settings_dark_x24") }
                .disabled(shown.isEmpty)
                .accessibilityLabel(editMode.isEditing ? "完成" : "管理")
                .accessibilityIdentifier("quick-search-manage")
                #endif
            }

            // 搜索词列表
            if case .failed = catalog.state {
                EhStateView(kind: .error(title: "无法读取快速搜索", message: ""),
                            primaryAction: ("重试", catalog.reload))
            } else if case .notLoaded = catalog.state {
                ProgressView("正在读取快速搜索")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                GalleryDrawerTip(text: "点击“+”来添加书签")
            } else {
                List {
                    ForEach(shown, id: \.id) { search in
                        let title = search.name ?? QuickSearchTitle.translateKeyword(search.keyword) ?? "未命名"
                        let scope = BrowseQuickSearchSnapshot.scopeTitle(search)
                        HStack(spacing: 8) {
                            Button {
                                guard !isManaging, let id = search.id,
                                      let current = catalog.record(id: id) else { return }
                                selectedSearch = current
                                onDismiss()
                            } label: {
                                // item_simple_list: one line, listItemSmall (16sp), 48 high.
                                Text(title)
                                    .font(.system(size: 16))
                                    .foregroundStyle(EhColor.textPrimary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            // Android shows the name only; the scope stays available to VoiceOver.
                            .accessibilityLabel([title, scope].compactMap { $0 }.joined(separator: ", "))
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
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    .onMove { from, to in
                        do {
                            try catalog.move(in: shown.compactMap(\.id), from: from, to: to)
                        } catch {
                            EhToast.failure("未能保存排序")
                        }
                    }
                    #if os(macOS)
                    .onDelete { offsets in
                        pendingDeletion = offsets.compactMap { shown.indices.contains($0) ? shown[$0] : nil }
                    }
                    #endif
                }
                #if os(iOS)
                .environment(\.editMode, $editMode)
                #endif
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("quick-search-records")
            }
        }
        .background(EhColor.windowBackground)
        .task { catalog.loadIfNeeded() }
        #if os(iOS)
        .onChange(of: shown.isEmpty) { if shown.isEmpty { editMode = .inactive } }
        #endif
        .alert("删除快速搜索？", isPresented: Binding(
            get: { !pendingDeletion.isEmpty },
            set: { if !$0 { pendingDeletion = [] } }
        ), presenting: pendingDeletion) { records in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                do { try catalog.delete(ids: records.compactMap(\.id)) }
                catch { EhToast.failure("未能删除快速搜索") }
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
    private let tagStore = SubscriptionTagStore.shared

    var body: some View {
        let load = LoadKey(page: page, scope: tagStore.scope)
        return VStack(spacing: 0) {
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
        .background(EhColor.windowBackground)
        // Android's drawer has no close button: a tap on the dimmed content closes it.
        // This one is that tap, at the drawer's edge, so VoiceOver can reach it too.
        .overlay(alignment: .topLeading) {
            Button(action: onDismiss) {
                Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭右侧抽屉")
            .accessibilityIdentifier("gallery-right-drawer-close")
            .offset(x: -44)
        }
        .task(id: load) {
            guard load.page == .subscriptions else { return }
            await tagStore.refresh(in: load.scope, force: true)
        }
    }

    private struct LoadKey: Hashable {
        let page: Page
        let scope: SubscriptionTagStore.Scope
    }

    private var quickSearch: some View {
        QuickSearchDrawerContent(selectedSearch: $selectedSearch, currentSearch: currentSearch,
                                 onDismiss: onDismiss,
                                 onSubscriptions: allowsSubscriptions ? { switchTo(.subscriptions) } : nil)
    }

    private var subscriptions: some View {
        let current = tagStore.scope
        let snapshot = tagStore.snapshot
        return VStack(spacing: 0) {
            // subscription_draw.xml: the subscriptions logo and 订阅 (SubscriptionDraw.java:103-114).
            EhDrawerToolbar(title: "订阅", logo: "ic_baseline_subscriptions_24",
                            titleSwitch: EhDrawerToolbarSwitch(identifier: "gallery-right-subscriptions",
                                                               destination: "书签栏",
                                                               action: { switchTo(.quickSearch) })) { EmptyView() }
            if let errorMessage = snapshot.loadError, snapshot.rows == nil {
                EhStateView(kind: .error(title: "无法加载订阅标签",
                                        message: errorMessage),
                            primaryAction: ("重试", { Task { await tagStore.refresh(in: current, force: true) } }))
            } else if let tags = snapshot.rows {
                if tags.isEmpty {
                    GalleryDrawerTip(text: "点击“+”来添加书签")
                } else {
                    List(tags) { tag in
                        Button {
                            onTag(tag.tagName)
                        } label: {
                            // item_subscription.xml: a 48dp row with a 16sp label.
                            Text(EhTagDatabase.shared.getTranslation(tag.tagName) ?? tag.tagName)
                                .font(.system(size: 16))
                                .foregroundStyle(EhColor.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gallery-right-tag-\(tag.userTagId)")
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            } else {
                ProgressView("正在加载订阅标签")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(EhColor.windowBackground)
    }

    private func switchTo(_ page: Page) {
        withAnimation(.easeInOut(duration: 0.24)) { self.page = page }
    }

}

/// The drawer's `tip` TextView: plain centred text.
private struct GalleryDrawerTip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    QuickSearchDrawerContent(selectedSearch: .constant(nil), currentSearch: nil, onDismiss: {})
}
