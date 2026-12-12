//
//  FilterView.swift
//  ehviewer apple
//
//  标签过滤管理视图
//

import SwiftUI
import EhDatabase

struct FilterView: View {
    private let store = GalleryFilterStore.shared
    @State private var showAddSheet = false
    @Environment(\.ehDialogs) private var dialogs

    var body: some View {
        List {
            Section {
                Text("规则适用于首页、搜索、订阅和排行等列表。"
                     + "仅在本机生效，不同步至 E-Hentai。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.textSecondary)
            }

            // 快速屏蔽 (对齐 Android BlackListActivity)
            Section("常用屏蔽") {
                ForEach(Self.quickBlockPresets, id: \.tag) { preset in
                    let blocked = store.isTagBlocked(preset.tag)
                    Button {
                        apply(.toggleTag(preset.tag))
                    } label: {
                        HStack(spacing: EhSpacing.row) {
                            Image(systemName: blocked
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(blocked
                                                 ? EhColor.accent : EhColor.textTertiary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.displayName).foregroundStyle(EhColor.textPrimary)
                                Text(preset.tag)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(EhColor.textTertiary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            // 按类型分组，而不是按「已启用 / 已禁用」分。
            //
            // 原来那样分有两个问题：同一条规则会在两个区之间跳来跳去，
            // 用户找不到刚才那条；而且要判断「我到底屏蔽了哪些标签」，
            // 得把两个区合起来看。按类型分组之后，「我屏蔽了哪些标签」
            // 一眼就能数清，启用与否由行上的开关表达。
            ForEach(Self.modeOrder, id: \.self) { mode in
                let rules = store.snapshot.rules.filter { $0.mode == mode }
                if !rules.isEmpty {
                    Section(Self.modeTitle(mode)) {
                        ForEach(rules, id: \.id) { filter in
                            FilterRow(filter: filter) { isOn in
                                if let id = filter.id { apply(.setEnabled(id: id, isOn)) }
                            }
                        }
                        .onDelete { offsets in
                            apply(.delete(ids: offsets.compactMap { rules[$0].id }))
                        }
                    }
                }
            }

            if store.snapshot.rules.isEmpty {
                Section {
                    Text("这里是屏蔽列表")
                        .font(EhFont.caption)
                        .foregroundStyle(EhColor.textSecondary)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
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

    /// FilterActivity.showTipDialog: 屏蔽画廊 over filter_tip, no buttons.
    private func showTip() {
        dialogs?.present(EhMessageDialog(
            title: "屏蔽画廊",
            message: "该屏蔽系统会在 EHentai 网站屏蔽系统的基础上继续屏蔽画廊。\n\n标题屏蔽项：排除标题含有该关键字的画廊。\n\n上传者屏蔽项：排除该上传者上传的画廊。\n\n标签屏蔽项：排除包含该标签的画廊，这会使获取画廊列表花费更多时间。\n\n标签组屏蔽项：排除包含该标签组的画廊，这会使获取画廊列表花费更多时间。",
            buttons: []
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

    // 快速屏蔽预设 (对齐 Android BlackList)
    private struct QuickBlockPreset {
        let displayName: String
        let tag: String
    }

    private static let quickBlockPresets: [QuickBlockPreset] = [
        QuickBlockPreset(displayName: "扶她 (Futanari)", tag: "female:futanari"),
        QuickBlockPreset(displayName: "R-18G (猎奇)", tag: "mixed:guro"),
        QuickBlockPreset(displayName: "人兽 (Bestiality)", tag: "female:bestiality"),
        QuickBlockPreset(displayName: "兽人 (Furry)", tag: "male:furry"),
        QuickBlockPreset(displayName: "NTR (寝取)", tag: "female:netorare"),
        QuickBlockPreset(displayName: "药物 (Drug)", tag: "female:drugs"),
    ]

    private static let modeOrder = [2, 3, 0, 1, 4, 5]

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

struct FilterRow: View {
    let filter: FilterRecord
    /// 开关真正生效的回调。
    ///
    /// 此前这里是 `Toggle("", isOn: .constant(filter.enable))` 配
    /// `.onChange(of: filter.enable)`：常量绑定不会变，onChange 观察的又是
    /// 模型值——点开关什么都不会发生。整个控件是死的。
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { filter.enable }, set: { onToggle($0) })) {
            // 规则用等宽字体：过滤规则常含通配符与冒号，
            // 比例字体下 `l` `1` `I` 这类字符难以核对
            Text(filter.text ?? "")
                .font(.system(size: 14, design: .monospaced))
                .foregroundStyle(filter.enable ? EhColor.textPrimary : EhColor.textTertiary)
        }
        .accessibilityIdentifier("gallery-filter-rule-\(filter.text ?? "")")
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
