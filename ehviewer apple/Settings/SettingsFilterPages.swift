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
                    .ehPreferenceInset()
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
        .ehPushedPageHeader(title)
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

/// 排除语言: ExcludedLanguagesActivity (scene_excluded_languages.xml). 取消 / 确定, then
/// 全选 / 全取消 / 反选, the 语言 原作 翻译 改写 header, and a row of three check boxes per
/// language. Only 确定 saves: Android's `x`-joined language codes (`xl` in uconfig).
struct SettingsExcludedLanguagesView: View {
    @Bindable private var settings = AppSettings.shared
    @State private var selections: [[Bool]] = Array(repeating: [false, false, false], count: Self.names.count)
    @State private var loaded = false
    private var finish = EhFinishActivity()

    /// LANGUAGE_STR_IDS (values-zh-rCN).
    private static let names = [
        "日语", "英语", "汉语", "荷兰语", "法语", "德语", "匈牙利语", "意大利语", "韩语",
        "波兰语", "葡萄牙语", "俄语", "西班牙语", "泰语", "越南语", "N/A", "其他",
    ]

    /// LANGUAGES: original, translated, rewrite per language, in row order.
    private static let codes: [String] = [
        EhConfig.japaneseOriginal, EhConfig.japaneseTranslated, EhConfig.japaneseRewrite,
        EhConfig.englishOriginal, EhConfig.englishTranslated, EhConfig.englishRewrite,
        EhConfig.chineseOriginal, EhConfig.chineseTranslated, EhConfig.chineseRewrite,
        EhConfig.dutchOriginal, EhConfig.dutchTranslated, EhConfig.dutchRewrite,
        EhConfig.frenchOriginal, EhConfig.frenchTranslated, EhConfig.frenchRewrite,
        EhConfig.germanOriginal, EhConfig.germanTranslated, EhConfig.germanRewrite,
        EhConfig.hungarianOriginal, EhConfig.hungarianTranslated, EhConfig.hungarianRewrite,
        EhConfig.italianOriginal, EhConfig.italianTranslated, EhConfig.italianRewrite,
        EhConfig.koreanOriginal, EhConfig.koreanTranslated, EhConfig.koreanRewrite,
        EhConfig.polishOriginal, EhConfig.polishTranslated, EhConfig.polishRewrite,
        EhConfig.portugueseOriginal, EhConfig.portugueseTranslated, EhConfig.portugueseRewrite,
        EhConfig.russianOriginal, EhConfig.russianTranslated, EhConfig.russianRewrite,
        EhConfig.spanishOriginal, EhConfig.spanishTranslated, EhConfig.spanishRewrite,
        EhConfig.thaiOriginal, EhConfig.thaiTranslated, EhConfig.thaiRewrite,
        EhConfig.vietnameseOriginal, EhConfig.vietnameseTranslated, EhConfig.vietnameseRewrite,
        EhConfig.notApplicableOriginal, EhConfig.notApplicableTranslated, EhConfig.notApplicableRewrite,
        EhConfig.otherOriginal, EhConfig.otherTranslated, EhConfig.otherRewrite,
    ]

    var body: some View {
        VStack(spacing: 0) {
            buttonRow([("取消", "excluded-languages-cancel", true, { finish() }),
                       ("确定", "excluded-languages-ok", true, save)])
            buttonRow([("全选", "excluded-languages-select-all", false, { setAll { _ in true } }),
                       ("全取消", "excluded-languages-deselect-all", false, { setAll { _ in false } }),
                       ("反选", "excluded-languages-invert", false, { setAll { !$0 } })])
            HStack(spacing: 0) {
                ForEach(["语言", "原作", "翻译", "改写"], id: \.self) { title in
                    Text(title)
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 8)
            EhPreferenceDivider().ehPreferenceInset(.horizontal)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Self.names.indices, id: \.self) { row in languageRow(row) }
                }
                .ehPreferenceInset(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(EhColor.windowBackground)
        .ehPushedPageHeader("排除语言")
        .onAppear(perform: load)
    }

    /// Weighted ButtonInCard texts (14 bold, at least 48 high) split by 1dp dividers, padded
    /// keyline / 8 above. The first row is `colorAccent`, the second `colorPrimary`.
    private func buttonRow(_ buttons: [(String, String, Bool, () -> Void)]) -> some View {
        HStack(spacing: 0) {
            ForEach(buttons.indices, id: \.self) { index in
                if index > 0 {
                    EhColor.divider.frame(width: 1).padding(.vertical, 8)
                }
                let button = buttons[index]
                Button(action: button.3) {
                    Text(button.0)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(button.2 ? EhColor.accent : EhColor.primary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(EhPreferenceRowButtonStyle())
                .accessibilityIdentifier(button.1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .ehPreferenceInset(.horizontal)
        .padding(.top, 8)
    }

    /// item_excluded_languages.xml: the name, then three check boxes, four equal columns.
    private func languageRow(_ row: Int) -> some View {
        HStack(spacing: 0) {
            Text(Self.names[row])
                .font(.system(size: 14))
                .foregroundStyle(EhColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(0..<3, id: \.self) { column in
                let checked = selections[row][column]
                Button { selections[row][column].toggle() } label: {
                    EhCheckBox(checked: checked)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.names[row]) \(["原作", "翻译", "改写"][column])")
                .accessibilityValue(checked ? "已选中" : "未选中")
                .accessibilityIdentifier("excluded-languages-\(row)-\(column)")
            }
        }
    }

    private func setAll(_ transform: (Bool) -> Bool) {
        selections = selections.map { $0.map(transform) }
    }

    /// onInit: every decimal code of the stored `x`-joined list checks its box.
    private func load() {
        guard !loaded else { return }
        loaded = true
        let stored = Set((settings.excludedLanguages ?? "").split(separator: "x").map(String.init))
        for (index, code) in Self.codes.enumerated() where stored.contains(code) {
            selections[index / 3][index % 3] = true
        }
    }

    /// The OK button: the checked codes joined by `x`, then the site's uconfig follows.
    private func save() {
        let checked = Self.codes.enumerated().filter { selections[$0.offset / 3][$0.offset % 3] }.map(\.element)
        settings.excludedLanguages = checked.joined(separator: "x")
        EhConfigSync.apply()
        finish()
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
                .ehPreferenceInset(.horizontal)
                .frame(minHeight: EhPreferenceMetrics.oneLineHeight)
                .ehPreferenceDivider(slot > 0)
            }
        }
        .ehPushedPageHeader("收藏夹名称")
    }
}
