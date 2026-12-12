//
//  SettingsFilterPages.swift
//  ehviewer apple
//
//  The account's uconfig search filters and the favourite folder names, as
//  switch lists in the preference style. Leaving a filter page syncs it to the
//  site (`EhConfigSync`).
//

import SwiftUI
import EhSettings

/// A switch per bit of an integer mask.
private struct SettingsBitmaskList: View {
    let title: String
    var note: String?
    let options: [(label: String, bit: Int)]
    @Binding var mask: Int

    var body: some View {
        EhPreferenceList {
            if let note {
                Text(note)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EhPreferenceMetrics.inset)
            }
            ForEach(Array(options.enumerated()), id: \.element.bit) { index, option in
                EhSwitchPreference(
                    title: option.label,
                    isOn: Binding(get: { mask & option.bit != 0 },
                                  set: { mask = $0 ? mask | option.bit : mask & ~option.bit })
                )
                .ehPreferenceDivider(index > 0 || note != nil)
            }
        }
        .navigationTitle(title)
        .onDisappear { EhConfigSync.apply() }
    }
}

/// 主页分类显示: the categories the front page and searches show.
struct SettingsDefaultCategoriesView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        SettingsBitmaskList(
            title: "主页分类显示",
            options: [("同人志 (Doujinshi)", 1), ("漫画 (Manga)", 2), ("画师CG (Artist CG)", 4),
                      ("游戏CG (Game CG)", 8), ("欧美 (Western)", 512), ("非H (Non-H)", 256),
                      ("图集 (Image Set)", 16), ("Cosplay", 32), ("亚洲 (Asian Porn)", 64), ("杂项 (Misc)", 128)],
            mask: $settings.defaultCategories
        )
    }
}

/// 排除标签组: namespaces left out of searches.
struct SettingsExcludedNamespacesView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        SettingsBitmaskList(
            title: "排除标签组",
            note: "已选中的命名空间将从搜索结果的标签列表中排除",
            options: [("Reclass", 1), ("Language", 2), ("Parody", 4), ("Character", 8), ("Group", 16),
                      ("Artist", 32), ("Male", 64), ("Female", 128), ("Mixed", 256), ("Cosplayer", 512),
                      ("Other", 1024), ("Temp", 2048)],
            mask: $settings.excludedTagNamespaces
        )
    }
}

/// 排除语言: languages hidden on the front page and in searches. Stored as a decimal string.
struct SettingsExcludedLanguagesView: View {
    @Bindable private var settings = AppSettings.shared

    private static let languages = [
        "Japanese", "English", "Chinese", "Dutch", "French", "German", "Hungarian", "Italian", "Korean",
        "Polish", "Portuguese", "Russian", "Spanish", "Thai", "Vietnamese", "N/A", "Other",
    ]

    var body: some View {
        SettingsBitmaskList(
            title: "排除语言",
            note: "已选中的语言将从搜索结果中排除",
            options: Self.languages.enumerated().map { ($0.element, 1 << $0.offset) },
            mask: Binding(get: { Int(settings.excludedLanguages ?? "0") ?? 0 },
                          set: { settings.excludedLanguages = String($0) })
        )
    }
}

/// 收藏夹名称: the ten cloud favourite folders' local names.
struct SettingsFavoriteNamesView: View {
    var body: some View {
        EhPreferenceList {
            ForEach(0..<10, id: \.self) { slot in
                HStack(spacing: 16) {
                    Text("收藏夹 \(slot)")
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.textSecondary)
                    TextField("名称", text: Binding(get: { AppSettings.shared.favCatName(slot) },
                                                  set: { AppSettings.shared.setFavCatName(slot, $0) }))
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, EhPreferenceMetrics.inset)
                .frame(minHeight: EhPreferenceMetrics.oneLineHeight)
                .ehPreferenceDivider(slot > 0)
            }
        }
        .navigationTitle("收藏夹名称")
    }
}
