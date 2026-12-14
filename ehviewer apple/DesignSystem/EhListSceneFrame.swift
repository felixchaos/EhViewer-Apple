//
//  EhListSceneFrame.swift
//  ehviewer apple
//
//  The frame of Android's list scenes (scene_gallery_list.xml, scene_favorites.xml):
//  the list fills the page, the SearchBar card floats over its top, and the
//  FabLayout sits in the bottom-right corner. Scrolling the list down moves the
//  card off the top and shrinks the primary FAB away; scrolling up brings both
//  back (SearchBarMover, GalleryListScene.hideActionFab).
//
//  The list keeps one constant top margin, so hiding the card never moves rows.
//

#if os(iOS)
import SwiftUI

struct EhListSceneFrame<Content: View, Card: View>: View {
    /// Scrolling the list down moves the card and the primary FAB aside (`EhTabBarScrollVisibility`).
    let hidesChromeOnScroll: Bool
    @Binding var isFabExpanded: Bool
    let fabItems: [EhFabItem]
    var showsFab = true
    var fabIdentifierPrefix = "fab"
    /// The primary FAB's own action (Favorites leaves selection with it); nil toggles the column.
    var fabPrimaryAction: (() -> Void)? = nil
    var fabPrimaryLabel = "更多操作"
    var fabAutoCancel = true
    /// Scrolling down hides the primary FAB (`hideActionFab`); Favorites keeps it.
    var hidesFabOnScroll = true
    @ViewBuilder let content: () -> Content
    @ViewBuilder let card: () -> Card

    @Environment(\.ehWindowMetrics) private var windowMetrics
    @Environment(\.ehTabBarScrollVisibility) private var scrollVisibility
    @State private var cardHeight = EhSearchBarMetrics.rowHeight

    /// The list was scrolled down: the card and the primary FAB step aside. Read here, where they
    /// are drawn, so a hide or reveal re-evaluates this frame and not the page around the list.
    private var isChromeHidden: Bool {
        hidesChromeOnScroll && scrollVisibility?.fillsWindow == true
    }

    var body: some View {
        ZStack(alignment: .top) {
            content()
                // gallery_padding_top_search_bar: the first row starts below the card.
                .contentMargins(.top, EhSearchBarMetrics.contentTopInset, for: .scrollContent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            card()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { cardHeight = $0 }
                .padding(.horizontal, EhSearchBarMetrics.sideInset(windowMetrics))
                .padding(.top, EhSearchBarMetrics.topInset)
                .offset(y: isChromeHidden ? -(cardHeight + EhSearchBarMetrics.topInset + 8) : 0)
                .animation(.easeInOut(duration: 0.3), value: isChromeHidden)
                .allowsHitTesting(!isChromeHidden)
                .accessibilityHidden(isChromeHidden)
        }
        // Android's status bar is solid `colorPrimaryDark`: rows and the hidden card pass under it.
        .overlay(alignment: .top) { EhStatusBarStrip() }
        .overlay(alignment: .bottomTrailing) {
            if showsFab {
                EhFabLayout(isExpanded: $isFabExpanded, items: fabItems,
                            isPrimaryHidden: hidesFabOnScroll && isChromeHidden,
                            primaryAction: fabPrimaryAction, primaryLabel: fabPrimaryLabel,
                            identifierPrefix: fabIdentifierPrefix, autoCancel: fabAutoCancel)
            }
        }
        .onChange(of: isChromeHidden) { _, hidden in
            // A column the page holds open (selection) stays open.
            if hidden, fabAutoCancel { isFabExpanded = false }
        }
    }
}
#endif
