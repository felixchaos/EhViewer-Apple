//
//  TagSelectorView.swift
//  ehviewer apple
//
//  标签选择器 — 对齐 Android 上游 2026-03 新增的 TagSelectorActivity
//
//  搜索框里手打 `f:"big breasts$"` 这种语法既难记又容易打错，
//  这里按命名空间分组浏览，点一下就拼进搜索框。
//  数据直接来自已有的 EhTagDatabase（含中文翻译），不需要额外接口。
//

import SwiftUI
import EhSettings

struct TagSelectorView: View {
    private let confirmLabel: String
    private let onConfirm: ([String]) -> Void

    init(onPick: @escaping (String) -> Void) {
        self.init(confirmLabel: "加入搜索") { $0.forEach(onPick) }
    }

    init(confirmLabel: String, onConfirm: @escaping ([String]) -> Void) {
        self.confirmLabel = confirmLabel
        self.onConfirm = onConfirm
    }

    @Environment(\.dismiss) private var dismiss

    @State private var namespaces: [String] = []
    @State private var selectedNamespace = "female"
    @State private var filter = ""
    @State private var tags: [TagEntry] = []
    @State private var picked: [String] = []
    @State private var searchTokens: [String] = []
    @State private var isFilterFocused = false

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if namespaces.isEmpty {
                    EhStateView(kind: .empty(
                        symbol: "tag.slash",
                        title: "标签数据库未下载",
                        message: "在「设置 → 更新标签翻译数据库」下载。"
                    ))
                } else {
                    namespacePicker
                    // 用统一搜索框而不是 .searchable：后者在 iOS 26 渲染在
                    // 屏幕底部，它自带的清除叉会被误认成「确认」按钮，
                    // 而真正的「加入搜索」在工具栏里反而看不见。
                    EhSearchBar(
                        text: $filter,
                        tokens: $searchTokens,
                        placeholder: "在本组内筛选",
                        showsCancelButton: false,
                        isFocused: $isFilterFocused
                    )
                    Divider()
                    tagGrid
                }
            }
            .navigationTitle("选择标签")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            // 确认动作放底部常驻条而不是工具栏：勾选是在页面中下部完成的，
            // 手指就在那一带；而且它要显示「已选 N 个」，工具栏塞不下。
            .safeAreaInset(edge: .bottom) {
                if !picked.isEmpty {
                    HStack(spacing: EhSpacing.row) {
                        Text("已选 \(picked.count) 个")
                            .font(EhFont.caption)
                            .foregroundStyle(EhColor.textSecondary)
                        Spacer()
                        Button("清空") { picked.removeAll() }
                            .font(EhFont.caption)
                            .foregroundStyle(EhColor.textSecondary)
                        Button(confirmLabel) {
                            onConfirm(picked)
                            dismiss()
                        }
                        .font(EhFont.button)
                        .foregroundStyle(EhColor.onPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(EhColor.primary))
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, EhSpacing.page)
                    .padding(.vertical, 10)
                    .background(EhColor.card)
                }
            }
            .task { await loadNamespaces() }
            .onChange(of: selectedNamespace) { _, _ in reloadTags() }
            .onChange(of: filter) { _, _ in reloadTags() }
        }
    }

    // MARK: - 分组切换

    private var namespacePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(namespaces, id: \.self) { namespace in
                    let isSelected = namespace == selectedNamespace
                    Button {
                        selectedNamespace = namespace
                    } label: {
                        Text(Self.displayName(namespace))
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? EhColor.tagGroupBackground : EhColor.controlHighlight,
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? EhColor.onPrimary : EhColor.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    // MARK: - 标签网格

    private var tagGrid: some View {
        ScrollView {
            if tags.isEmpty {
                Text(filter.isEmpty ? "本组无标签" : "无匹配标签")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(tags) { tag in
                        tagChip(tag)
                    }
                }
                .padding()
            }
        }
    }

    private func tagChip(_ tag: TagEntry) -> some View {
        let keyword = EhTagDatabase.rebuildKeyword(tag.english)
        let isPicked = picked.contains(keyword)

        return Button {
            if isPicked {
                picked.removeAll { $0 == keyword }
            } else {
                picked.append(keyword)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(tag.chinese.isEmpty ? tag.bareEnglish : tag.chinese)
                    .font(.footnote)
                    .lineLimit(1)
                // 中英都显示 —— 搜索语法用的是英文，只给中文会让人搜不到
                if !tag.chinese.isEmpty {
                    Text(tag.bareEnglish)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                isPicked ? EhColor.accent.opacity(0.18) : EhColor.controlHighlight,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isPicked ? EhColor.accent : EhColor.accent.opacity(0), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 数据

    private func loadNamespaces() async {
        let available = EhTagDatabase.shared.availableNamespaces()
        namespaces = available
        if let first = available.first, !available.contains(selectedNamespace) {
            selectedNamespace = first
        }
        reloadTags()
    }

    private func reloadTags() {
        tags = EhTagDatabase.shared
            .tags(inNamespace: selectedNamespace, filter: filter)
            .map { TagEntry(chinese: $0.chinese, english: $0.english) }
    }

    private static func displayName(_ namespace: String) -> String {
        switch namespace {
        case "female":    return "女性"
        case "male":      return "男性"
        case "mixed":     return "混合"
        case "artist":    return "艺术家"
        case "group":     return "团体"
        case "parody":    return "原作"
        case "character": return "角色"
        case "cosplayer": return "扮演者"
        case "language":  return "语言"
        case "other":     return "其他"
        case "reclass":   return "重分类"
        case "misc":      return "杂项"
        default:          return namespace
        }
    }
}

struct TagEntry: Identifiable, Hashable {
    let chinese: String
    /// 完整 `namespace:tag`
    let english: String

    var id: String { english }

    /// 去掉命名空间前缀后的标签本体
    var bareEnglish: String {
        english.split(separator: ":", maxSplits: 1).last.map(String.init) ?? english
    }
}
