//
//  EhSearchBarCard.swift
//  ehviewer apple
//
//  Android SearchBar (docs/android-spec/shell.md §4): a card that floats over
//  the top of a list. One 48pt row: navigation icon, the page title, and one
//  action icon. Tapping the title turns the row into a search field; the left
//  icon then leaves search and the right icon clears the text. It is the
//  page's only header.
//

import SwiftUI

enum EhSearchBarMetrics {
    static let rowHeight: CGFloat = 48
    /// `gallery_search_bar_margin_v`
    static let topMargin: CGFloat = 8
    /// `gallery_padding_top_search_bar`: lists start their first row below the card.
    static let contentTopInset: CGFloat = 64

    /// CardView.Normal sets `cardUseCompatPadding` with a 2dp max elevation and 2dp corners:
    /// the card is drawn inside its bounds by maxElevation + (1 − cos 45°) × radius at the
    /// sides and 1.5 × maxElevation + (1 − cos 45°) × radius above and below.
    static let compatPaddingH: CGFloat = 2 + (1 - cos(.pi / 4)) * 2
    static let compatPaddingV: CGFloat = 3 + (1 - cos(.pi / 4)) * 2

    /// The drawn card's distance from the window's sides: `gallery_search_bar_margin_h`
    /// (EhWindowMetrics) plus the compat padding. Phone 8.6, tablet 22.6 / 78.6 (measured
    /// 8.8, 23, 79).
    static func sideInset(_ window: EhWindowMetrics) -> CGFloat {
        window.gallerySearchBarMarginH + compatPaddingH
    }

    /// The drawn card's distance below the status bar: `gallery_search_bar_margin_v` plus the
    /// compat padding (measured 12 on both baselines).
    static let topInset: CGFloat = topMargin + compatPaddingV
}

struct EhSearchBarCard<Field: View, Below: View>: View {
    let title: String
    /// The title row has become a search field.
    let isEditing: Bool
    /// The right icon in the resting state: + opens the search panel on the
    /// gallery list; Favorites uses the magnifier.
    var restingAction = RestingAction(symbol: "plus", label: "搜索选项", identifier: "search-bar-action")
    var navigationDisabled = false
    /// SearchBar.setLeftDrawable: a fixed left icon that does nothing (the downloads search
    /// dialog's big_download) in place of navigation and the exit arrow.
    var leadingDrawable: String? = nil
    var titleIdentifier = "search-bar-title"
    let onTitleTap: () -> Void
    let onRestingAction: () -> Void
    let onExitEditing: () -> Void
    /// Right icon while editing. Android clears the text.
    let onClear: () -> Void
    /// Replaces the clear icon while editing: Favorites submits with its magnifier.
    var editingAction: RestingAction? = nil
    var onEditingAction: (() -> Void)? = nil
    @ViewBuilder let field: () -> Field
    /// Content that drops out of the card below the row (suggestions).
    @ViewBuilder var below: () -> Below

    struct RestingAction {
        let symbol: String
        let label: String
        let identifier: String
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // `v_*_x24` icons are filled with `drawableColorPrimary`.
                leading.foregroundStyle(EhColor.drawablePrimary)
                Group {
                    if isEditing {
                        field()
                    } else {
                        Button(action: onTitleTap) {
                            Text(title)
                                .font(.system(size: 20))
                                .foregroundStyle(EhColor.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(navigationDisabled)
                        .accessibilityLabel(title)
                        .accessibilityHint("搜索")
                        .accessibilityIdentifier(titleIdentifier)
                    }
                }
                .frame(maxWidth: .infinity)
                trailing.foregroundStyle(EhColor.drawablePrimary)
            }
            .frame(height: EhSearchBarMetrics.rowHeight)
            below()
        }
        // CardView.Normal: `contentColorPrimary`, 2dp corners, 2dp elevation.
        .background(EhColor.card, in: RoundedRectangle(cornerRadius: 2, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
    }

    @ViewBuilder
    private var leading: some View {
        if let leadingDrawable {
            EhDrawableIcon(leadingDrawable, size: 24)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
        } else if isEditing {
            iconButton(EhDrawableIcon("v_arrow_left_dark_x24"), label: "退出搜索", identifier: "search-bar-exit",
                       action: onExitEditing)
        } else {
            #if os(iOS)
            EhSceneNavigationButton(drawerDisabled: navigationDisabled)
            #else
            Color.clear.frame(width: 12)
            #endif
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if isEditing {
            if let editingAction, let onEditingAction {
                iconButton(Image(systemName: editingAction.symbol), label: editingAction.label,
                           identifier: editingAction.identifier, action: onEditingAction)
            } else {
                iconButton(EhDrawableIcon("v_close_dark_x24"), label: "清除", identifier: "search-bar-clear", action: onClear)
            }
        } else {
            iconButton(Image(systemName: restingAction.symbol), label: restingAction.label,
                       identifier: restingAction.identifier, action: onRestingAction)
                .disabled(navigationDisabled)
        }
    }

    private func iconButton<Icon: View>(_ icon: Icon, label: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon
                .font(.title3)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// The SearchBar hint's ImageSpan: v_magnify_x24 at 1.25 × the 16sp edit text, ahead of
/// the hint text while the field is empty (GalleryListScene.setSearchBarHint,
/// FavoritesScene's hint).
struct EhSearchHintMagnifier: View {
    var body: some View {
        EhDrawableIcon("v_magnify_x24", size: 19)
            .foregroundStyle(EhColor.textTertiary)
            .accessibilityHidden(true)
    }
}

extension EhSearchBarCard where Below == EmptyView {
    init(title: String, isEditing: Bool,
         restingAction: RestingAction = RestingAction(symbol: "plus", label: "搜索选项", identifier: "search-bar-action"),
         navigationDisabled: Bool = false, titleIdentifier: String = "search-bar-title",
         onTitleTap: @escaping () -> Void, onRestingAction: @escaping () -> Void,
         onExitEditing: @escaping () -> Void, onClear: @escaping () -> Void,
         @ViewBuilder field: @escaping () -> Field) {
        self.init(title: title, isEditing: isEditing, restingAction: restingAction,
                  navigationDisabled: navigationDisabled, titleIdentifier: titleIdentifier,
                  onTitleTap: onTitleTap, onRestingAction: onRestingAction,
                  onExitEditing: onExitEditing, onClear: onClear, field: field, below: { EmptyView() })
    }
}
