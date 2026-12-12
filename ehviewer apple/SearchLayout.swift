//
//  SearchLayout.swift
//  ehviewer apple
//
//  Android SearchLayout (widget/SearchLayout.java, docs/android-spec/gallery-list.md §B):
//  the search panel a gallery list shows in place of its rows while the SearchBar is in
//  its search state. Cards for 普通搜索 (search_normal.xml) and, with the switch on,
//  高级选项 (widget_advance_search_table.xml), then the 图片搜索 | 标签检索 row
//  (search_action.xml). The search itself runs from the scene's search FAB.
//

import SwiftUI
import EhModels

/// widget_category_table.xml: five rows of two, labels not translated (strings.xml).
private let categoryGrid: [[(category: EhCategory, name: String)]] = [
    [(.doujinshi, "DOUJINSHI"), (.manga, "MANGA")],
    [(.artistCG, "ARTIST CG"), (.gameCG, "GAME CG")],
    [(.western, "WESTERN"), (.nonH, "NON-H")],
    [(.imageSet, "IMAGE SET"), (.cosplay, "COSPLAY")],
    [(.asianPorn, "ASIAN PORN"), (.misc, "MISC")],
]

struct SearchLayout: View {
    @Binding var state: AdvancedSearchState
    /// search_image_toggle: switches the panel to image search.
    var onImageSearch: () -> Void
    /// tv_tag_search_entrance: opens TagSelectorActivity.
    var onTagSelector: () -> Void

    @State private var size = CGSize(width: 390, height: 844)
    @State private var showsHelp = false
    private enum PageField: Hashable { case from, to }
    @FocusState private var focusedField: PageField?

    /// sw600dp widens the padding; sw720dp-land widens the side margin again (dimens.xml).
    private var isLarge: Bool { min(size.width, size.height) >= 600 }
    private var marginH: CGFloat {
        if min(size.width, size.height) >= 720 && size.width > size.height { return 76 }
        return isLarge ? 20 : 4
    }
    /// `keyline_margin`: the cards' inner padding.
    private var keyline: CGFloat { isLarge ? 24 : 16 }

    var body: some View {
        ScrollView {
            // search_layout_interval between items, search_layout_margin_h/v around them.
            VStack(spacing: isLarge ? 4 : 0) {
                normalCard
                if state.enableAdvance { advanceCard }
                actionRow
            }
            .padding(.horizontal, marginH)
            .padding(.vertical, 4)
            // gallery_padding_bottom_fab: the last card scrolls clear of the search FAB.
            .padding(.bottom, EhFabMetrics.contentClearance)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(EhColor.windowBackground)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
        .accessibilityIdentifier("search-layout")
        // SearchLayout.onClick: the help icon shows `search_tip` as a message with no
        // buttons; touching outside closes it.
        .ehWindowOverlay(isPresented: showsHelp) {
            EhMessageDialog(message: Self.searchTip, identifier: "search-mode-help-dialog",
                            buttons: [], onCancel: { showsHelp = false })
        }
    }

    private static let searchTip = "全站搜索：就是搜索。\n\n订阅搜索：在订阅中搜索。\n\n按上传者搜索：列出该上传者上传的画廊。其他选项会被忽略。\n\n按标签搜索：列出含有该标签的画廊。其他选项会被忽略。"

    // MARK: - Cards (search_category.xml)

    /// CardView.Normal with 2dp margin; a 48dp CategoryTitle row, then the content,
    /// `keyline_margin` at the sides and the bottom.
    private func card<Content: View>(_ title: String, titleIdentifier: String? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // TextAppearance.CategoryTitle: Small (14sp) bold in `textColorThemeAccent`.
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(EhColor.textThemeAccent)
                .lineLimit(1)
                .frame(height: 48)
                .accessibilityIdentifier(titleIdentifier ?? "")
            content()
        }
        .padding(.horizontal, keyline)
        .padding(.bottom, keyline)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The elevation belongs to the card's shape; on the whole view it would also
        // shadow every label and category button inside.
        .background {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(EhColor.card)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
        }
        .padding(2)
    }

    private var normalCard: some View {
        card("普通搜索", titleIdentifier: "advanced-search-normal-title") {
            categoryTable
                .padding(.bottom, 8)
            searchModeGrid
                .padding(.top, 8)
            HStack(spacing: 0) {
                Button { showsHelp = true } label: {
                    EhDrawableIcon("v_help_circle_x24")
                        .foregroundStyle(EhColor.drawablePrimary)
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索帮助")
                .accessibilityIdentifier("search-mode-help")
                Spacer(minLength: 8)
                advanceSwitch
            }
        }
    }

    /// search_enable_advance: a SwitchCompat with its 14sp text before the switch.
    private var advanceSwitch: some View {
        Button { state.enableAdvance.toggle() } label: {
            HStack(spacing: 16) {
                Text("Enable advanced options")
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
                    .multilineTextAlignment(.trailing)
                EhAndroidSwitch(isOn: state.enableAdvance)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // One switch element for VoiceOver and UI tests.
        .accessibilityRepresentation {
            Toggle("Enable advanced options", isOn: $state.enableAdvance).toggleStyle(.switch)
        }
        .accessibilityIdentifier("advanced-search-enable")
    }

    // MARK: Category table (CategoryTable)

    private var categoryTable: some View {
        // category_table_item_margin 4 on each side: 8 between buttons.
        VStack(spacing: 8) {
            ForEach(categoryGrid.indices, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(categoryGrid[row], id: \.category) { item in
                        categoryButton(item.category, name: item.name)
                    }
                }
            }
        }
    }

    /// CategoryText: a 40dp white bold Subhead on the category colour. An excluded
    /// category keeps its colour under CheckTextView's #8a000000 mask.
    private func categoryButton(_ category: EhCategory, name: String) -> some View {
        let isSelected = state.isCategorySelected(category)
        return Text(name)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(category.color)
            .overlay { if !isSelected { Color.black.opacity(0x8a / 255.0) } }
            .contentShape(Rectangle())
            .onTapGesture { state.toggleCategory(category) }
            .onLongPressGesture { state.longPressCategory(category) }
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Search mode (RadioGridGroup, two columns)

    private var searchModeGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 0) {
            GridRow {
                searchModeRadio(.normal)
                searchModeRadio(.subscription)
            }
            GridRow {
                searchModeRadio(.uploader)
                searchModeRadio(.tag)
            }
        }
    }

    private func searchModeRadio(_ mode: SearchMode) -> some View {
        Button {
            state.searchMode = mode
        } label: {
            // AppCompatRadioButton: a 48dp row, the ring 6 in, 14sp text 32 from the edge,
            // wrapping inside its own column.
            HStack(spacing: 6) {
                EhRadioMark(isOn: state.searchMode == mode)
                    .padding(.leading, 6)
                Text(LocalizedStringKey(mode.label))
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("advanced-search-mode-\(mode.rawValue)")
        .accessibilityAddTraits(state.searchMode == mode ? .isSelected : [])
    }

    // MARK: - Advanced options (AdvanceSearchTable)

    private var advanceCard: some View {
        card("高级选项") {
            VStack(spacing: 0) {
                advRow {
                    advCheck("Search Gallery Name", isOn: $state.searchGalleryName)
                    advCheck("Search Gallery Tags", isOn: $state.searchGalleryTags)
                }
                advRow {
                    advCheck("Search Gallery Description", isOn: $state.searchGalleryDescription)
                    advCheck("Search Torrent Filenames", isOn: $state.searchTorrentFilenames)
                }
                advRow {
                    advCheck("Only Show With Torrents", isOn: $state.onlyShowWithTorrents)
                    advCheck("Search Low-Power Tags", isOn: $state.searchLowPowerTags)
                }
                advRow {
                    advCheck("Search Downvoted Tags", isOn: $state.searchDownvotedTags)
                    advCheck("Search Expunged Galleries", isOn: $state.searchExpungedGalleries)
                }
                advRow {
                    advCheck("Minimum Rating:", isOn: $state.enableMinRating)
                        .accessibilityIdentifier("advanced-search-minimum-rating")
                    ratingSpinner
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // The pages row: a wrap_content checkbox, then two 64dp fields around 到, 4dp apart.
                HStack(spacing: 8) {
                    advCheck("Pages:", isOn: $state.enablePageRange, fills: false)
                        .accessibilityIdentifier("advanced-search-page-range")
                    pageField("Minimum pages", text: $state.pageFrom, field: .from,
                              identifier: "advanced-search-page-from")
                    Text("to")
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.textPrimary)
                    pageField("Maximum pages", text: $state.pageTo, field: .to,
                              identifier: "advanced-search-page-to")
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                Text("Disable default filters for:")
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                HStack(spacing: 8) {
                    advCheck("Language", isOn: $state.disableLanguageFilter)
                    advCheck("Uploader", isOn: $state.disableUploaderFilter)
                    advCheck("Tags", isOn: $state.disableTagFilter)
                }
            }
        }
    }

    /// search_min_rating: an always-shown Spinner whose closed state is the entry in
    /// simple_spinner_item's 16sp; it opens the four entries.
    private var ratingSpinner: some View {
        Menu {
            Picker("", selection: $state.minRating) {
                ForEach(2...5, id: \.self) { stars in
                    Text(Self.ratingTitle(stars)).tag(stars)
                }
            }
        } label: {
            Text(Self.ratingTitle(state.minRating))
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .frame(minHeight: 48, alignment: .leading)
                .padding(.leading, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The strings table keys each entry whole ("2 stars"), not as a format.
    private static func ratingTitle(_ stars: Int) -> String {
        NSLocalizedString("\(stars) stars", comment: "")
    }

    private func pageField(_ placeholder: LocalizedStringKey, text: Binding<String>, field: PageField,
                           identifier: String) -> some View {
        // A 64dp AppCompat EditText: no hint, 16sp text over a 2dp underline that takes
        // `colorControlActivated` while focused.
        TextField("", text: text)
            .accessibilityLabel(Text(placeholder))
            .accessibilityIdentifier(identifier)
            .focused($focusedField, equals: field)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .textFieldStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(EhColor.textPrimary)
            .tint(EhColor.accent)
            .padding(.horizontal, 4)
            .frame(width: 64, height: 40)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(focusedField == field ? EhColor.accent : EhColor.textSecondary)
                    .frame(height: focusedField == field ? 2 : 1)
                    .padding(.bottom, 6)
            }
    }

    /// widget_advance_search_table.xml rows: two equal columns 8dp apart, 4dp row margins.
    private func advRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.vertical, 4)
    }

    private func advCheck(_ title: LocalizedStringKey, isOn: Binding<Bool>, fills: Bool = true) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            // CheckBox: 48dp tall, the box 7 in, 14sp text 32 from the edge that wraps
            // inside its own column.
            HStack(spacing: 7) {
                EhCheckBox(checked: isOn.wrappedValue)
                    .padding(.leading, 7)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    // MARK: - Action row (search_action.xml)

    private var actionRow: some View {
        HStack(spacing: 0) {
            actionText("图片搜索", identifier: "search-image-toggle", action: onImageSearch)
            // A 1dp × 24dp divider between the two actions.
            Rectangle()
                .fill(EhColor.divider)
                .frame(width: 1, height: 24)
            actionText("标签检索", identifier: "search-tag-selector", action: onTagSelector)
        }
    }

    /// 14sp bold `colorAccent` text centred in half the row, at least 48dp tall.
    private func actionText(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(EhColor.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// GalleryListScene's `search_fab`: a regular FAB in `widgetColorThemeAccent` that runs the
/// search. It takes the primary FAB's corner while the SearchBar is searching.
struct EhSearchFab: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EhDrawableIcon("v_magnify_dark_x24")
                .foregroundStyle(EhColor.fabIcon)
                .frame(width: EhFabMetrics.primarySize, height: EhFabMetrics.primarySize)
                .background(Circle().fill(EhColor.fabMini))
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("搜索")
        .accessibilityIdentifier("search-fab")
        .padding(.trailing, EhFabMetrics.cornerMargin)
        .padding(.bottom, EhFabMetrics.cornerMargin)
        // selectSearchFab: it scales in from 0 while turning from -45°.
        .transition(.scale(scale: 0).combined(with: .rotate(-45)))
    }
}

private extension AnyTransition {
    static func rotate(_ degrees: Double) -> AnyTransition {
        .modifier(active: RotationModifier(degrees: degrees), identity: RotationModifier(degrees: 0))
    }
}

private struct RotationModifier: ViewModifier {
    let degrees: Double
    func body(content: Content) -> some View { content.rotationEffect(.degrees(degrees)) }
}
