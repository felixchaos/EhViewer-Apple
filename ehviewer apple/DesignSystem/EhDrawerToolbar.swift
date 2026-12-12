//
//  EhDrawerToolbar.swift
//  ehviewer apple
//
//  The Toolbar at the top of a right drawer (drawer_list_rv.xml, bookmarks_draw.xml,
//  subscription_draw.xml): `actionBarSize` (56, 64 from sw600dp) on `toolbarColor`, an optional
//  logo and a white 20sp title at `contentInsetStart` (16, 24 from sw600dp), white 48dp actions at the end, and the 8dp `shadow_bottom` over the list below. Then the
//  drawer's list rows (`EhDrawerListRow`).
//

import SwiftUI

/// A tap on the gallery drawer's toolbar turns to its other page (BookmarksDraw.java:137,
/// SubscriptionDraw.java:119).
struct EhDrawerToolbarSwitch {
    let identifier: String
    /// The page it turns to, for the accessibility hint.
    let destination: String
    /// Nil while the other page is unavailable (no subscriptions signed out).
    let action: (() -> Void)?
}

struct EhDrawerToolbar<Actions: View>: View {
    let title: String
    var logo: String? = nil
    var titleSwitch: EhDrawerToolbarSwitch? = nil
    @ViewBuilder let actions: () -> Actions
    @Environment(\.ehWindowMetrics) private var windowMetrics

    var body: some View {
        HStack(spacing: 0) {
            if let titleSwitch {
                Button { titleSwitch.action?() } label: {
                    heading.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(titleSwitch.action == nil)
                .accessibilityLabel(title)
                .accessibilityHint(titleSwitch.action == nil ? "" : "切换到\(titleSwitch.destination)")
                .accessibilityIdentifier(titleSwitch.identifier)
            } else {
                heading
                Spacer(minLength: 8)
            }
            HStack(spacing: 0) { actions() }
                .buttonStyle(EhToolbarButtonStyle())
                .padding(.trailing, 4)
        }
        .foregroundStyle(EhColor.onToolbar)
        .frame(height: windowMetrics.toolbarHeight)
        .background(EhColor.toolbar)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 8)
                .offset(y: 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .zIndex(1)
    }

    private var heading: some View {
        HStack(spacing: 8) {
            if let logo { EhDrawableIcon(logo) }
            Text(title)
                .font(.system(size: 20, weight: .medium))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, windowMetrics.toolbarContentInset)
    }
}

/// item_drawer_favorites.xml / item_download_label_list.xml: the name and its count on one
/// 48dp row (`listPreferredItemHeightSmall`, `textAppearanceListItemSmall`, 16dp insets), with
/// the list's divider under it.
struct EhDrawerListRow: View {
    let title: String
    let count: Int
    var isSelected = false
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text(title)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(count.formatted())
            }
            // AppCompat Subhead: 16sp.
            .font(.system(size: 16))
            .foregroundStyle(EhColor.textPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(EhColor.divider).frame(height: 1).accessibilityHidden(true)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
