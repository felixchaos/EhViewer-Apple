//
//  FilterView.swift
//  ehviewer apple
//
//  FilterActivity: the gallery filter rules by type
//

import SwiftUI
import EhDatabase

struct FilterView: View {
    private let store = GalleryFilterStore.shared
    @State private var showAddSheet = false
    @Environment(\.ehDialogs) private var dialogs
    @Environment(\.ehWindowMetrics) private var windowMetrics

    /// activity_filter.xml: a list padded `keyline_margin` of the rules under their type's
    /// header (item_filter_header.xml), each an item_filter.xml card: the delete icon, then the
    /// text, struck through while the rule is off; a tap on the text turns it on or off. Empty,
    /// the centred `big_filter` tip.
    var body: some View {
        Group {
            if store.snapshot.rules.isEmpty {
                EhTip(drawable: "big_filter", text: "这里是屏蔽列表", drawablePadding: 16,
                      identifier: "filter-tip-empty")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Self.modeOrder, id: \.self) { mode in
                            let rules = store.snapshot.rules.filter { $0.mode == mode }
                            if !rules.isEmpty {
                                header(Self.modeTitle(mode))
                                ForEach(rules, id: \.id) { filter in
                                    FilterRow(filter: filter, onToggle: { isOn in
                                        if let id = filter.id { apply(.setEnabled(id: id, isOn)) }
                                    }, onDelete: { confirmDelete(filter) })
                                }
                            }
                        }
                    }
                    .padding(windowMetrics.keylineMargin)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground)
        // FilterActivity's Toolbar, menu/activity_filter.xml: 添加 `always`, 提示 `ifRoom`
        // (room for both in every window, as in 黑名单).
        .ehPushedPageHeader("屏蔽画廊") {
            Button { showAddSheet = true } label: { EhDrawableIcon("v_plus_dark_x24") }
                .accessibilityLabel("添加")
                .accessibilityIdentifier("filter-add")
            Button(action: showTip) { EhDrawableIcon("v_info_outline_dark_x24") }
                .accessibilityLabel("提示")
                .accessibilityIdentifier("filter-tip")
        }
        .ehWindowOverlay(isPresented: showAddSheet) {
            AddFilterDialog(onAdd: { text, mode in apply(.add(mode: mode, text: text)) },
                            onClose: { showAddSheet = false })
        }
    }

    /// item_filter_header.xml: `TextAppearance.AppCompat.Title` (20sp medium), padded 8.
    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(EhColor.textPrimary)
            .padding(8)
            .accessibilityAddTraits(.isHeader)
    }

    /// FilterActivity.showTipDialog: 屏蔽画廊 over filter_tip, no buttons.
    private func showTip() {
        dialogs?.present(EhMessageDialog(
            title: "屏蔽画廊",
            message: "该屏蔽系统会在 EHentai 网站屏蔽系统的基础上继续屏蔽画廊。\n\n标题屏蔽项：排除标题含有该关键字的画廊。\n\n上传者屏蔽项：排除该上传者上传的画廊。\n\n标签屏蔽项：排除包含该标签的画廊，这会使获取画廊列表花费更多时间。\n\n标签组屏蔽项：排除包含该标签组的画廊，这会使获取画廊列表花费更多时间。",
            buttons: []
        ))
    }

    /// showDeleteFilterDialog: 删除屏蔽项“%s”？ with 删除.
    private func confirmDelete(_ filter: FilterRecord) {
        guard let id = filter.id else { return }
        dialogs?.present(EhMessageDialog(
            message: "删除屏蔽项“\(filter.text ?? "")”？",
            identifier: "filter-delete-dialog",
            buttons: [EhDialogButton("删除", identifier: "filter-delete-confirm") { apply(.delete(ids: [id])) }]
        ))
    }

    @discardableResult
    private func apply(_ mutation: EhDatabase.GalleryFilterMutation) -> Bool {
        do {
            try store.apply(mutation)
            return true
        } catch {
            EhToast.failure("未能保存过滤规则")
            debugLog("Filter mutation failed: \(error)")
            return false
        }
    }

    /// FilterList's headers come title, uploader, tag, tag namespace; this port's two extra
    /// modes follow.
    private static let modeOrder = [0, 1, 2, 3, 4, 5]

    static func modeTitle(_ mode: Int) -> String {
        switch mode {
        case 0: return "标题"
        case 1: return "上传者"
        case 2: return "标签"
        case 3: return "标签组"
        case 4: return "上传者标签"
        case 5: return "语言"
        default: return "其它"
        }
    }
}

// MARK: - Filter Row

/// item_filter.xml: a ShadowLinearLayout on `contentColorPrimary` holding the 48dp delete icon
/// (`v_delete_x24`, padded 12) and the 48-high single-line text (16 inset, `text_little_small`),
/// a 1dp divider under them.
struct FilterRow: View {
    let filter: FilterRecord
    let onToggle: (Bool) -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onDelete) {
                    EhDrawableIcon("v_delete_x24")
                        .foregroundStyle(EhColor.drawablePrimary)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除")
                .accessibilityIdentifier("gallery-filter-delete-\(filter.text ?? "")")
                Button { onToggle(!filter.enable) } label: {
                    Text(filter.text ?? "")
                        .font(.system(size: 16))
                        .strikethrough(!filter.enable)
                        .foregroundStyle(EhColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(EhPreferenceRowButtonStyle())
                .accessibilityValue(filter.enable ? "已启用" : "已停用")
                .accessibilityIdentifier("gallery-filter-rule-\(filter.text ?? "")")
            }
            EhColor.divider.frame(height: 1)
        }
        .background(EhColor.card)
        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
    }
}

// MARK: - Add Filter Dialog

/// FilterActivity.showAddFilterDialog: 添加屏蔽项 with dialog_add_filter.xml, the mode
/// Spinner over the text field; 添加 keeps the dialog open to show 文本为空.
struct AddFilterDialog: View {
    let onAdd: (String, Int) -> Bool
    let onClose: () -> Void

    @State private var filterText = ""
    @State private var filterMode = 2  // 默认标签过滤
    @State private var error: String?
    @FocusState private var focused: Bool

    private let filterModes: [(Int, String)] = [
        (0, "标题"),
        (1, "上传者"),
        (2, "标签"),
        (3, "标签组"),
        (4, "上传者标签"),
        (5, "语言")
    ]

    var body: some View {
        EhAlertDialog(title: "添加屏蔽项", identifier: "filter-add-dialog",
                      buttons: [EhDialogButton("添加", identifier: "filter-add-confirm", dismisses: false) { add() }],
                      onCancel: onClose) {
            VStack(alignment: .leading, spacing: 16) {
                EhSpinner(options: filterModes.map { (value: $0.0, title: $0.1) }, selection: $filterMode,
                          identifier: "filter-add-mode")
                    .frame(maxWidth: .infinity, alignment: .leading)
                EhDialogTextField(hint: "屏蔽项文本", text: $filterText, error: error,
                                  identifier: "filter-add-text", focused: $focused, onSubmit: add)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
        .onAppear { focused = true }
    }

    private func add() {
        let text = filterText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            error = "文本为空"
            return
        }
        error = nil
        if onAdd(text, filterMode) { onClose() }
    }
}

#Preview {
    NavigationStack {
        FilterView()
    }
}
