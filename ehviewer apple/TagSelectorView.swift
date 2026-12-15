//
//  TagSelectorView.swift
//  ehviewer apple
//
//  TagSelectorActivity (activity_tag_selector.xml): the 已选标签 card, a three-column grid of
//  tag chips under each group's header with ▼ More / ▲ Collapse, and the 搜索 button at the
//  bottom. Tags come from EhTagDatabase (with their Chinese names).
//

import SwiftUI
import EhSettings

struct TagSelectorView: View {
    private let confirmLabel: String
    private let onConfirm: ([String]) -> Void

    init(onPick: @escaping (String) -> Void) {
        self.init(confirmLabel: "搜索") { $0.forEach(onPick) }
    }

    /// `confirmLabel`: Android's button reads 搜索 (`@string/search`); 我的标签 adds instead.
    init(confirmLabel: String = "搜索", onConfirm: @escaping ([String]) -> Void) {
        self.confirmLabel = confirmLabel
        self.onConfirm = onConfirm
    }

    private var finish = EhFinishActivity()
    @Environment(\.ehWindowMetrics) private var windowMetrics

    /// Groups in TagSelectorActivity.initGroupsStructure order: the twelve pinned languages,
    /// then eight namespaces, each showing 12 tags until ▼ More asks for 12 more.
    @State private var groups: [TagGroup] = TagGroup.initial
    /// keyword → shown name, in selection order (Android's LinkedHashMap).
    @State private var selected: [(key: String, show: String)] = []

    private static let batch = 12

    /// The body: the selected card, the tag grid (3 columns), the confirm bar.
    var body: some View {
        VStack(spacing: 0) {
            selectedCard
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                    ForEach($groups) { $group in
                        Section {
                            ForEach(group.visible) { item in chip(item) }
                        } header: {
                            groupHeader(group.title)
                        } footer: {
                            groupFooter($group)
                        }
                    }
                }
                .padding(.bottom, 80)
            }
            .accessibilityIdentifier("tag-selector-list")
            // The bottom panel: 16 padding, a 50 high Widget.AppCompat.Button.Colored.
            Button {
                onConfirm(selected.map(\.key))
                finish()
            } label: {
                Text(confirmLabel)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(EhColor.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(EhColor.accent, in: RoundedRectangle(cornerRadius: 2))
                    .shadow(color: .black.opacity(0.24), radius: 1.5, y: 1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(16)
            .background(EhColor.windowBackground.shadow(.drop(color: .black.opacity(0.18), radius: 4, y: -2)))
            .accessibilityIdentifier("tag-selector-confirm")
        }
        .background(EhColor.windowBackground)
        // TagSelectorActivity sets its title in code, in English.
        .ehPushedPageHeader("Tag Selector")
        // 标签库加载完成或更新时 loadGeneration 会变：加载期间打开的选择器要重新取标签
        .task(id: EhTagDatabase.shared.loadGeneration) { loadAll() }
    }

    // MARK: - Selected card (card_selected_tags)

    private var selectedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("已选标签")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Self.sectionTitle)
                .padding(.bottom, 8)
            if selected.isEmpty {
                Text("暂无已选标签")
                    .font(.system(size: 14))
                    .foregroundStyle(Self.emptyText)
                    .accessibilityIdentifier("tag-selector-empty")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(selectedGroups, id: \.title) { group in
                            // item_selected_tag_group.xml: a bold 14 title over the wrapping chips.
                            VStack(alignment: .leading, spacing: 0) {
                                Text(group.title)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Self.header)
                                    .padding(.bottom, 8)
                                GalleryTagFlowLayout {
                                    ForEach(group.tags, id: \.key) { tag in selectedChip(tag) }
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                        }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Self.cardBackground, in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tag-selector-selected")
    }

    /// A selected tag: `name ×` in 13 white on the pink chip; a tap removes it.
    private func selectedChip(_ tag: (key: String, show: String)) -> some View {
        Button { toggle(tag.key, show: tag.show) } label: {
            Text(tag.show + " \u{00D7}")
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Self.selectedBackground, in: Capsule())
                .padding(4)
        }
        .buttonStyle(.plain)
    }

    private var selectedGroups: [(title: String, tags: [(key: String, show: String)])] {
        var order: [String] = []
        var byNamespace: [String: [(key: String, show: String)]] = [:]
        for tag in selected {
            let namespace = groups.first { $0.keys.contains(tag.key) }?.namespace ?? ""
            if byNamespace[namespace] == nil { order.append(namespace) }
            byNamespace[namespace, default: []].append(tag)
        }
        let known = groups.map(\.namespace)
        order.sort { (known.firstIndex(of: $0) ?? .max) < (known.firstIndex(of: $1) ?? .max) }
        return order.map { namespace in
            (groups.first { $0.namespace == namespace }?.title ?? "其他", byNamespace[namespace] ?? [])
        }
    }

    // MARK: - Tag grid

    private func groupHeader(_ title: String) -> some View {
        // A TextView padded 32/48/16/16 px (12/18/6/6 dp), 18sp bold.
        Text(title)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(Self.header)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 18, leading: 12, bottom: 6, trailing: 6))
            .accessibilityAddTraits(.isHeader)
    }

    /// ▼ More / --- End --- centred, ▲ Collapse at the end once expanded.
    private func groupFooter(_ group: Binding<TagGroup>) -> some View {
        let value = group.wrappedValue
        let atEnd = value.visibleCount >= value.loaded.count
        return ZStack {
            Button {
                group.wrappedValue.visibleCount += Self.batch
            } label: {
                Text(atEnd ? "--- End ---" : "▼ More")
                    .font(.system(size: 14))
                    .foregroundStyle(Self.footer)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .disabled(atEnd)
            if value.visibleCount > value.initialCount {
                HStack {
                    Spacer()
                    Button { group.wrappedValue.visibleCount = value.initialCount } label: {
                        Text("▲ Collapse")
                            .font(.system(size: 12))
                            .foregroundStyle(EhRole(0xFF888888))
                            .padding(.leading, 9)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    /// item_tag_chip.xml: 8 margin, a 20-radius chip, 16/10 padding, 14sp, one line.
    private func chip(_ item: TagItem) -> some View {
        let isSelected = selected.contains { $0.key == item.key }
        return Button { toggle(item.key, show: item.show) } label: {
            Text(item.show)
                .font(.system(size: 14))
                .foregroundStyle(isSelected ? EhRole(0xFFFFFFFF) : Self.unselectedText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(isSelected ? Self.selectedBackground : Self.unselectedBackground,
                            in: RoundedRectangle(cornerRadius: 20))
                .overlay {
                    if !isSelected {
                        RoundedRectangle(cornerRadius: 20).strokeBorder(Self.unselectedBorder, lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tag-selector-chip-\(item.key)")
    }

    private func toggle(_ key: String, show: String) {
        if let index = selected.firstIndex(where: { $0.key == key }) {
            selected.remove(at: index)
        } else {
            selected.append((key, show))
        }
    }

    // MARK: - Data

    private func loadAll() {
        for index in groups.indices where groups[index].namespace != "language" {
            groups[index].loaded = EhTagDatabase.shared.tags(inNamespace: groups[index].namespace, limit: 600)
                .map { TagItem(key: EhTagDatabase.rebuildKeyword($0.english),
                               show: $0.chinese.isEmpty ? Self.bare($0.english) : $0.chinese) }
        }
    }

    private static func bare(_ english: String) -> String {
        english.split(separator: ":", maxSplits: 1).last.map(String.init) ?? english
    }

    // MARK: - Colours (TagSelectorActivity.initColors, light / night)

    private static let selectedBackground = EhRole(light: 0xFFF48FB1, dark: 0xFFAD1457, black: 0xFFAD1457)
    private static let unselectedBackground = EhRole(light: 0xFFFFFFFF, dark: 0xFF424242, black: 0xFF424242)
    private static let unselectedText = EhRole(light: 0xFF757575, dark: 0xFFE0E0E0, black: 0xFFE0E0E0)
    private static let unselectedBorder = EhRole(light: 0xFFE0E0E0, dark: 0xFF616161, black: 0xFF616161)
    private static let header = EhRole(light: 0xFF424242, dark: 0xFFF48FB1, black: 0xFFF48FB1)
    private static let footer = EhRole(light: 0xFF757575, dark: 0xFF888888, black: 0xFF888888)
    private static let sectionTitle = EhRole(light: 0xFF212121, dark: 0xFFE0E0E0, black: 0xFFE0E0E0)
    private static let emptyText = EhRole(light: 0xFF757575, dark: 0xFF888888, black: 0xFF888888)
    private static let cardBackground = EhRole(light: 0xFFFFFFFF, dark: 0xFF1E1E1E, black: 0xFF1E1E1E)
}

private struct TagItem: Identifiable, Hashable {
    let key: String
    let show: String
    var id: String { key }
}

private struct TagGroup: Identifiable {
    let title: String
    let namespace: String
    var loaded: [TagItem] = []
    let initialCount = 12
    var visibleCount = 12
    var id: String { namespace }
    var visible: [TagItem] { Array(loaded.prefix(visibleCount)) }
    var keys: Set<String> { Set(loaded.map(\.key)) }

    /// The pinned languages, with the names Android hard-codes for a Chinese system.
    static var initial: [TagGroup] {
        let languages: [(String, String)] = [
            ("chinese", "中文"), ("japanese", "日语"), ("korean", "韩语"), ("english", "英语"),
            ("russian", "俄语"), ("spanish", "西班牙语"), ("portuguese", "葡萄牙语"), ("french", "法语"),
            ("german", "德语"), ("polish", "波兰语"), ("thai", "泰语"), ("vietnamese", "越南语"),
        ]
        var language = TagGroup(title: "Language", namespace: "language")
        language.loaded = languages.map { TagItem(key: EhTagDatabase.rebuildKeyword("language:\($0.0)"), show: $0.1) }
        return [language] + [("Female", "female"), ("Male", "male"), ("Parody", "parody"),
                             ("Character", "character"), ("Group", "group"), ("Artist", "artist"),
                             ("Cosplayer", "cosplayer"), ("Location", "location")]
            .map { TagGroup(title: $0.0, namespace: $0.1) }
    }
}
