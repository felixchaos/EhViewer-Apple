//
//  EhPopupMenu.swift
//  ehviewer apple
//
//  Android's toolbar popup menu (AppCompat MenuPopupHelper): a card on `colorBackgroundFloating`
//  laid over the toolbar's end, 48dp rows of 16sp text, ▸ on an item that opens a submenu and a
//  radio button on items of a single-choice group. A submenu replaces the popup and shows its
//  title as a header. A tap outside dismisses it; nothing is dimmed. The app's one popup menu,
//  shown in the window layer (`ehWindowOverlay`) so that the tap outside reaches every edge.
//

import SwiftUI

struct EhPopupMenuItem: Identifiable {
    enum Kind: Equatable {
        case action
        /// Opens another popup (`<item><menu>…</menu></item>`).
        case submenu
        /// An item of a `checkableBehavior="single"` group.
        case radio(isChecked: Bool)
    }

    /// The accessibility identifier; titles are not unique across submenus.
    let id: String
    let title: String
    var kind: Kind = .action
    var isEnabled = true
    let action: () -> Void
}

enum EhPopupMenuMetrics {
    /// The popup overlaps the toolbar, 4dp below the status bar and 4dp from the end (shot 28).
    static let top: CGFloat = 4
    static let trailing: CGFloat = 4
    /// MenuPopup widths: at least 112dp (`abc_popup_menu_*`), at most 280dp here.
    static let minWidth: CGFloat = 112
    static let maxWidth: CGFloat = 280
    static let rowHeight: CGFloat = 48
}

struct EhPopupMenu: View {
    /// A submenu's header.
    var title: String? = nil
    let items: [EhPopupMenuItem]
    let identifier: String
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            card
                .padding(.top, EhPopupMenuMetrics.top)
                .padding(.trailing, EhPopupMenuMetrics.trailing)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(EhColor.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(minHeight: EhPopupMenuMetrics.rowHeight)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(items) { item in row(item) }
        }
        .padding(.vertical, 8)
        .frame(minWidth: EhPopupMenuMetrics.minWidth, maxWidth: EhPopupMenuMetrics.maxWidth, alignment: .leading)
        .fixedSize()
        // The elevation shadow belongs to the card, not to every row's text.
        .background {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(EhColor.windowBackground)
                .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier)
        .accessibilityAction(.escape, onDismiss)
    }

    private func row(_ item: EhPopupMenuItem) -> some View {
        Button(action: item.action) {
            HStack(spacing: 16) {
                Text(item.title)
                    .font(.system(size: 16))
                    .foregroundStyle(item.isEnabled ? EhColor.textPrimary : EhColor.textTertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch item.kind {
                case .action:
                    EmptyView()
                case .submenu:
                    // abc_ic_arrow_drop_right_black_24dp
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(EhColor.drawablePrimary)
                        .accessibilityHidden(true)
                case .radio(let isChecked):
                    EhRadioMark(isOn: isChecked)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: EhPopupMenuMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .accessibilityAddTraits(item.kind == .radio(isChecked: true) ? .isSelected : [])
        .accessibilityIdentifier(item.id)
    }
}
