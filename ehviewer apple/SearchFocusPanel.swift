import SwiftUI

struct SearchFocusPanel: View {
    let text: String
    let query: String
    let history: [String]
    var onPickSuggestion: (String) -> Void
    var onRemoveHistory: (String) -> Void
    var onPickHistory: (String) -> Void
    var onOpenTagSelector: () -> Void
    var onOpenAdvancedSearch: () -> Void
    var onOpenQuickSearch: () -> Void
    var isAdvancedActive: Bool
    var onSearchFullSite: (() -> Void)? = nil
    var onOpenLink: ((GallerySearchLink) -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GalleryQuerySuggestionRows(query: query, completionText: text,
                                           history: history, identifierPrefix: "browse-query",
                                           onRemoveHistory: onRemoveHistory, onPickHistory: onPickHistory,
                                           onPickTag: onPickSuggestion, onOpenLink: onOpenLink)
                if let onSearchFullSite {
                    entryRow(symbol: "globe", title: "搜全站", subtitle: "不限于订阅",
                             action: onSearchFullSite)
                        .accessibilityIdentifier("浏览-搜全站")
                }

                sectionHeader("更多方式")
                entryRow(
                    symbol: "bookmark",
                    title: "快速搜索",
                    subtitle: "保存好的搜索条件，一点即用",
                    action: onOpenQuickSearch
                )
                entryRow(
                    symbol: "tag",
                    title: "标签选择器",
                    subtitle: "按命名空间选择标签",
                    action: onOpenTagSelector
                )
                entryRow(
                    symbol: isAdvancedActive
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle",
                    title: "高级搜索",
                    subtitle: isAdvancedActive ? "已设置筛选条件" : "分类、评分、页数范围",
                    tint: isAdvancedActive ? EhColor.accent : EhColor.textSecondary,
                    action: onOpenAdvancedSearch
                )
                .accessibilityIdentifier("gallery-advanced-focus-entry")
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.never)
        .background(EhColor.windowBackground)
    }

    // MARK: - 组件

    private func sectionHeader(
        _ title: String, trailing: String? = nil,
        action: (title: String, run: () -> Void)? = nil
    ) -> some View {
        HStack {
            Text(title).ehSectionHeader()
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(EhFont.footnote)
                    .foregroundStyle(EhColor.textTertiary)
            }
            if let action {
                Button(action.title, action: action.run)
                    .font(EhFont.footnote)
                    .foregroundStyle(EhColor.accent)
            }
        }
        .padding(.horizontal, EhSpacing.page)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private func entryRow(
        symbol: String, title: String, subtitle: String,
        tint: EhRole = EhColor.textSecondary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: EhSpacing.row) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(EhFont.body).foregroundStyle(EhColor.textPrimary)
                    Text(subtitle).font(EhFont.footnote).foregroundStyle(EhColor.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(EhColor.textTertiary)
            }
            .padding(.horizontal, EhSpacing.page)
            // 整行 52pt 高，远高于 44pt 的最小点按目标——
            // 这正是把它们从搜索胶囊里挪出来的原因
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { EhHairline(inset: EhSpacing.page + 36) }
    }

}
