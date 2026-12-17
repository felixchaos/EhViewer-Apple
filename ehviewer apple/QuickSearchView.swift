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
    /// The search 添加书签 is naming, and the name typed so far.
    @State private var pendingSave: QuickSearchRecord?
    @State private var saveName = ""
    @State private var saveError: String?
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    #endif
    @Binding var selectedSearch: QuickSearchRecord?
    let currentSearch: QuickSearchRecord?
    /// The list shows an image search, which cannot be a bookmark (image_search_not_quick_search).
    var isImageSearch = false
    let onDismiss: () -> Void
    var onSubscriptions: (() -> Void)? = nil
    /// Settings.getQuickSearchTip: 读我 comes before the first 添加书签 until 知道了 is checked.
    @AppStorage("quick_search_tip") private var showsSaveTip = true
    @State private var showingSaveTip = false
    @State private var saveTipChecked = false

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
                Button { requestSave() } label: { EhDrawableIcon("v_plus_dark_x24") }
                .disabled(currentSearch == nil && !isImageSearch)
                .accessibilityLabel("添加书签")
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
                EhStateView(kind: .error(title: "无法读取书签", message: ""),
                            primaryAction: ("重试", catalog.reload))
            } else if case .notLoaded = catalog.state {
                ProgressView("正在读取书签")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                GalleryDrawerTip(text: "点击“+”来添加书签")
            } else {
                List {
                    ForEach(shown, id: \.id) { search in
                        let title = Self.title(search)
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
        .ehWindowOverlay(isPresented: showingSaveTip) { saveTipDialog }
        .ehWindowOverlay(isPresented: pendingSave != nil) {
            EhTextFieldDialog(title: "添加书签", text: $saveName, hint: "书签栏", error: saveError,
                              identifier: "quick-search-add-dialog", fieldIdentifier: "quick-search-add-name",
                              buttons: [EhDialogButton("确定", identifier: "quick-search-add-confirm",
                                                       dismisses: false) { commitSave() }],
                              onCancel: { pendingSave = nil })
        }
        .ehWindowOverlay(isPresented: !pendingDeletion.isEmpty) {
            let record = pendingDeletion.first
            EhMessageDialog(title: "删除书签",
                            message: "删除“\(record.map(Self.title) ?? "")”？",
                            identifier: "quick-search-delete-dialog",
                            buttons: [EhDialogButton("确定", identifier: "quick-search-delete-confirm") {
                                let ids = pendingDeletion.compactMap(\.id)
                                pendingDeletion = []
                                do { try catalog.delete(ids: ids) }
                                catch { EhToast.failure("未能删除书签") }
                            }],
                            onCancel: { pendingDeletion = [] })
        }
    }

    private static func title(_ search: QuickSearchRecord) -> String {
        title(search, translates: AppSettings.shared.showTagTranslations)
    }

    /// BookmarksDraw.onCreate: with tag translation on, a saved name of exactly two `:` parts
    /// shows translated (TagTranslationUtil.getTagCN), whatever named it. A record without a
    /// name (iOS only) shows its translated keyword.
    static func title(_ search: QuickSearchRecord, translates: Bool,
                      lookup: (String) -> String? = EhTagDatabase.shared.getTranslation) -> String {
        if let name = search.name {
            return TagTranslationUtil.displayName(name, translates: translates, lookup: lookup)
        }
        return QuickSearchTitle.translateKeyword(search.keyword) ?? "未命名"
    }

    /// showQuickSearchTipDialog: CheckBoxDialogBuilder's 读我 message with an unchecked 知道了;
    /// 确定 remembers a checked box, then goes on to the name dialog.
    private var saveTipDialog: some View {
        EhAlertDialog(title: "读我", identifier: "quick-search-tip-dialog",
                      buttons: [EhDialogButton("确定", identifier: "quick-search-tip-confirm") {
                          showingSaveTip = false
                          if saveTipChecked { showsSaveTip = false }
                          continueSave()
                      }],
                      onCancel: { showingSaveTip = false }) {
            VStack(alignment: .leading, spacing: 0) {
                Text("画廊列表的状态将被保存为书签。如果你想保存搜索面板的状态，请先执行搜索。")
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
                Button { saveTipChecked.toggle() } label: {
                    HStack(spacing: 12) {
                        EhCheckBox(checked: saveTipChecked)
                        Text("知道了")
                            .font(.system(size: 14))
                            .foregroundStyle(EhColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, minHeight: EhDialogMetrics.rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(saveTipChecked ? .isSelected : [])
                .accessibilityIdentifier("quick-search-tip-check")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
    }

    /// The drawer's +: 读我 first while Settings.getQuickSearchTip holds (BookmarksDraw:115-119).
    private func requestSave() {
        if showsSaveTip {
            saveTipChecked = false
            showingSaveTip = true
        } else {
            continueSave()
        }
    }

    /// GalleryListScene.showAddQuickSearchDialog: an image search is refused; a search the bar
    /// already holds is not added twice; otherwise EditTextDialogBuilder asks for its name,
    /// prefilled with the list's title.
    private func continueSave() {
        if isImageSearch {
            EhToast.info("无法添加图片搜索为书签")
            return
        }
        guard let currentSearch else { return }
        if let existing = catalog.records.first(where: { Self.sameSearch($0, currentSearch) }) {
            EhToast.info("已存在相同的书签，名称为“\(Self.title(existing))”。")
            return
        }
        saveName = Self.title(currentSearch)
        saveError = nil
        pendingSave = currentSearch
    }

    private func commitSave() {
        guard var record = pendingSave else { return }
        let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            saveError = "名称为空"
            return
        }
        if catalog.records.contains(where: { Self.title($0) == name }) {
            saveError = "已存在相同名称"
            return
        }
        record.name = name
        pendingSave = nil
        do {
            try catalog.save(record)
            Haptics.success()
        } catch {
            EhToast.failure("书签保存失败")
        }
    }

    private static func sameSearch(_ a: QuickSearchRecord, _ b: QuickSearchRecord) -> Bool {
        a.mode == b.mode && a.category == b.category && (a.keyword ?? "") == (b.keyword ?? "")
            && a.advanceSearch == b.advanceSearch && a.minRating == b.minRating
            && a.pageFrom == b.pageFrom && a.pageTo == b.pageTo
    }
}

struct GalleryRightDrawerPages: View {
    private enum Page: Hashable { case quickSearch, subscriptions }

    let allowsSubscriptions: Bool
    @Binding var selectedSearch: QuickSearchRecord?
    let currentSearch: QuickSearchRecord?
    var isImageSearch = false
    /// ListUrlBuilder.getKeyword of the applied request: what 添加标签 subscribes.
    var currentKeyword: String? = nil
    let onTag: (String) -> Void
    let onDismiss: () -> Void

    @State private var page: Page = .quickSearch
    private let tagStore = SubscriptionTagStore.shared
    /// The tag 添加标签 is about to send, with the scope it was read in.
    @State private var pendingTagScope: SubscriptionTagStore.Scope?
    @State private var pendingTagText = ""
    @State private var showsSubscriptionsScene = false
    #if os(iOS)
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif

    var body: some View {
        let _ = EhBodyCounter.count("GalleryRightDrawerPages")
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
                                 isImageSearch: isImageSearch, onDismiss: onDismiss,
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
                                                               action: { switchTo(.quickSearch) })) {
                // drawer_gallery_list: 添加 (always) adds the list's tag, 设置 opens 标签栏.
                Button { requestAddTag() } label: { EhDrawableIcon("v_plus_dark_x24") }
                    .accessibilityLabel("添加")
                    .accessibilityIdentifier("gallery-right-subscription-add")
                Button { openSubscriptionsScene() } label: { EhDrawableIcon("v_settings_dark_x24") }
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("gallery-right-subscription-settings")
            }
            if snapshot.isMutating {
                // requestTag: the ProgressView replaces the list while the site adds the tag.
                EhProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在添加标签")
            } else if let errorMessage = snapshot.loadError, snapshot.rows == nil {
                EhStateView(kind: .error(title: "无法加载订阅标签",
                                        message: errorMessage),
                            primaryAction: ("重试", { Task { await tagStore.refresh(in: current, force: true) } }))
            } else if let tags = snapshot.rows {
                if tags.isEmpty {
                    GalleryDrawerTip(text: "点击“+”来添加书签")
                } else {
                    let translates = AppSettings.shared.showTagTranslations
                    List(tags) { tag in
                        Button {
                            onTag(tag.tagName)
                        } label: {
                            // item_subscription.xml: a 48dp row with a 16sp label (UserTag.getName).
                            Text(TagTranslationUtil.displayName(tag.tagName, translates: translates))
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
        .ehWindowOverlay(isPresented: pendingTagScope != nil) { addTagDialog }
        .ehActivity(isPresented: $showsSubscriptionsScene) { SubscriptionsScene() }
    }

    /// SubscriptionDraw.addNewTag: 未登录 for a guest; the list's tag (GalleryListScene
    /// .getAddTagName) else 标签不可用; then EditTextDialogBuilder 添加标签 over the tag, hinted 标签栏,
    /// with 订阅 (positive) and 排除 (negative).
    private func requestAddTag() {
        guard AccountProfileStore.shared.isSignedIn else {
            EhToast.info("未登录")
            return
        }
        guard let name = addTagName() else { return }
        pendingTagText = name
        pendingTagScope = tagStore.scope
    }

    /// GalleryListScene.getAddTagName: an image search is refused (its own tip), a search
    /// without a keyword and a tag already subscribed (duplicate_quick_search) have no tag.
    /// Android's toast queue then shows 标签不可用 after the tip; the app's single toast keeps
    /// the more specific tip.
    private func addTagName() -> String? {
        if isImageSearch {
            EhToast.info("无法添加图片搜索为书签")
            return nil
        }
        guard let keyword = currentKeyword, !keyword.isEmpty else {
            EhToast.info("标签不可用")
            return nil
        }
        if let existing = tagStore.snapshot.rows?.first(where: { $0.tagName == keyword }) {
            EhToast.info("已存在相同的书签，名称为“\(existing.tagName)”。")
            return nil
        }
        return keyword
    }

    private var addTagDialog: some View {
        EhTextFieldDialog(title: "添加标签", text: $pendingTagText, hint: "标签栏",
                          identifier: "gallery-right-add-tag-dialog", fieldIdentifier: "gallery-right-add-tag-name",
                          buttons: [
                              EhDialogButton("排除", identifier: "gallery-right-add-tag-hide") { commitAddTag(hidden: true) },
                              EhDialogButton("订阅", identifier: "gallery-right-add-tag-watch") { commitAddTag(hidden: false) },
                          ],
                          onCancel: { pendingTagScope = nil })
    }

    /// requestTag: tagname_new with tagwatch_new (订阅) or taghide_new (排除); the drawer's list
    /// shows what the site returns.
    private func commitAddTag(hidden: Bool) {
        guard let scope = pendingTagScope else { return }
        pendingTagScope = nil
        let name = pendingTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            if await tagStore.add([name], in: scope, hidden: hidden) == .failed {
                EhToast.failure(tagStore.snapshot.operationError ?? "修改订阅标签失败")
            }
        }
    }

    /// SubscriptionDraw.seeDetailPage: 未登录 for a guest, 订阅内容为空 before the list has
    /// loaded, else SubscriptionsScene as a scene of its own.
    private func openSubscriptionsScene() {
        guard AccountProfileStore.shared.isSignedIn else {
            EhToast.info("未登录")
            return
        }
        guard tagStore.snapshot.rows != nil else {
            EhToast.info("订阅内容为空")
            return
        }
        #if os(iOS)
        if let sceneNavigation {
            sceneNavigation.open(EhScenePage(kind: "subscriptions") { AnyView(SubscriptionsScene()) })
            return
        }
        #endif
        showsSubscriptionsScene = true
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
