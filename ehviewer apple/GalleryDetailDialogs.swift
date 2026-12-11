//
//  GalleryDetailDialogs.swift
//  ehviewer apple
//
//  Android's AlertDialog and PopupMenu as the gallery detail scenes use them:
//  the tag long-press dialog, remove-download, block-uploader, the comment item
//  dialog, the vote status list, the previews go-to dialog and the detail's
//  three-dot menu (GalleryDetailScene, GalleryCommentsScene, GalleryPreviewsScene).
//

import SwiftUI

/// AppCompat AlertDialog metrics (abc_alert_dialog_material.xml, `dialogPreferredPadding`).
enum GalleryDialogMetrics {
    static let padding: CGFloat = 24
    static let maxWidth: CGFloat = 320
    static let itemHeight: CGFloat = 48
    static let cornerRadius: CGFloat = 2
}

/// A dialog card over a dimmed window. A tap outside cancels it, like Android's
/// `setCanceledOnTouchOutside(true)` default.
struct GalleryDialogFrame<Content: View>: View {
    let identifier: String
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: GalleryDialogMetrics.maxWidth)
                // The elevation shadow belongs to the card, not to its text.
                .background {
                    RoundedRectangle(cornerRadius: GalleryDialogMetrics.cornerRadius)
                        .fill(EhColor.windowBackground)
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 24)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier(identifier)
                .accessibilityAction(.escape, onCancel)
        }
    }
}

/// One AlertDialog button: `colorPrimary`, Button text appearance (14sp medium).
struct GalleryDialogButton {
    let title: String
    var identifier: String? = nil
    let action: () -> Void
}

/// The button bar: neutral at the start, negative then positive at the end.
struct GalleryDialogButtonBar: View {
    var neutral: GalleryDialogButton? = nil
    var negative: GalleryDialogButton? = nil
    var positive: GalleryDialogButton? = nil

    var body: some View {
        HStack(spacing: 0) {
            if let neutral { button(neutral) }
            Spacer(minLength: 0)
            if let negative { button(negative) }
            if let positive { button(positive) }
        }
        .padding(8)
    }

    private func button(_ button: GalleryDialogButton) -> some View {
        Button(action: button.action) {
            Text(button.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(EhColor.primary)
                .padding(.horizontal, 8)
                .frame(minWidth: 64, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(button.identifier ?? "")
    }
}

/// `AlertDialog.Builder` with an optional title, an optional message, `setItems` rows and
/// up to three buttons.
struct GalleryAlertDialog: View {
    struct Item {
        let title: String
        var identifier: String? = nil
        let action: () -> Void
    }

    var title: String? = nil
    var message: String? = nil
    var items: [Item] = []
    var neutral: GalleryDialogButton? = nil
    var negative: GalleryDialogButton? = nil
    var positive: GalleryDialogButton? = nil
    let identifier: String
    let onCancel: () -> Void

    var body: some View {
        GalleryDialogFrame(identifier: identifier, onCancel: onCancel) {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(verbatim: title)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(EhColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, GalleryDialogMetrics.padding)
                        .padding(.top, GalleryDialogMetrics.padding)
                        .padding(.bottom, items.isEmpty && message == nil ? 0 : 12)
                        .accessibilityAddTraits(.isHeader)
                }
                if let message {
                    Text(verbatim: message)
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, GalleryDialogMetrics.padding)
                        .padding(.top, title == nil ? GalleryDialogMetrics.padding : 8)
                }
                if !items.isEmpty {
                    ViewThatFits(in: .vertical) {
                        rows
                        ScrollView { rows }
                    }
                    .padding(.top, title == nil && message == nil ? 8 : 0)
                }
                if neutral != nil || negative != nil || positive != nil {
                    GalleryDialogButtonBar(neutral: neutral, negative: negative, positive: positive)
                        .padding(.top, items.isEmpty ? 16 : 0)
                } else {
                    Spacer().frame(height: 8)
                }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                Button(action: items[index].action) {
                    Text(verbatim: items[index].title)
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: GalleryDialogMetrics.itemHeight, alignment: .leading)
                        .padding(.horizontal, GalleryDialogMetrics.padding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(items[index].identifier ?? "")
            }
        }
    }
}

extension View {
    /// Shows the dialog built for `item` over this scene (Android dialogs sit over the
    /// activity window, not in a new screen).
    func galleryDialog<Item: Identifiable, Dialog: View>(
        item: Binding<Item?>, @ViewBuilder dialog: @escaping (Item) -> Dialog
    ) -> some View {
        overlay {
            if let value = item.wrappedValue {
                dialog(value)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: item.wrappedValue?.id)
    }
}

// MARK: - PopupMenu

/// Android `PopupMenu`: a floating list with no icons (Widget.AppCompat.PopupMenu,
/// 48dp rows, 16dp side padding, min width 112dp), shown over its anchor.
struct GalleryPopupMenu: View {
    struct Item {
        let title: String
        var identifier: String? = nil
        var enabled = true
        let action: () -> Void
    }

    let items: [Item]
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Button(action: item.action) {
                    Text(verbatim: item.title)
                        .font(.system(size: 16))
                        .foregroundStyle(item.enabled ? EhColor.textPrimary : EhColor.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 16)
                        .frame(minWidth: 112, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.enabled)
                .accessibilityIdentifier(item.identifier ?? "")
            }
        }
        .padding(.vertical, 8)
        .background(EhColor.windowBackground, in: RoundedRectangle(cornerRadius: 2))
        .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}
