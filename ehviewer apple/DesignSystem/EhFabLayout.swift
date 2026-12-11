//
//  EhFabLayout.swift
//  ehviewer apple
//
//  Android FabLayout (docs/android-spec/shell.md §5): one primary FAB in the
//  bottom-right corner, and a column of mini FABs above it that the primary
//  expands and collapses. Lists put their page actions here (go to, refresh,
//  random…), not in the search bar.
//

import SwiftUI

/// One mini FAB above the primary. Hidden items keep no space (Android GONE).
struct EhFabItem: Identifiable {
    let id: String
    let symbol: String
    let label: String
    /// Android draws the "random from this page" icon mirrored (scaleX = -1).
    var mirrored = false
    var isHidden = false
    let action: () -> Void
}

enum EhFabMetrics {
    /// `corner_fab_margin`
    static let cornerMargin: CGFloat = 16
    /// `fab_size` / `fab_min_size`
    static let primarySize: CGFloat = 56
    static let miniSize: CGFloat = 40
    /// `fab_layout_primary_margin` / `fab_layout_secondary_margin`
    static let primaryGap: CGFloat = 24
    static let miniGap: CGFloat = 16
    /// `ANIMATE_TIME`
    static let animation: Double = 0.3
    /// Space a list leaves under its last row so the primary FAB never covers it
    /// (`gallery_padding_bottom_fab`).
    static let contentClearance: CGFloat = 80
}

struct EhFabLayout: View {
    @Binding var isExpanded: Bool
    let items: [EhFabItem]
    /// Scrolling down hides the primary (scaled to 0); the column follows it.
    var isPrimaryHidden = false
    /// The primary's own action when the page has one (Favorites leaves
    /// selection with it). Nil toggles the column, as on the gallery list.
    var primaryAction: (() -> Void)? = nil
    var primaryLabel = "更多操作"
    var identifierPrefix = "fab"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleItems: [EhFabItem] { items.filter { !$0.isHidden } }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Auto-cancel: while expanded, a tap anywhere outside the buttons
            // collapses the column (FabLayout.setAutoCancel). No scrim.
            if isExpanded {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { setExpanded(false) }
                    .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                ZStack {
                    // A collapsed column is gone (Android INVISIBLE), not parked under the
                    // primary: parked minis hang below the screen edge and stretch the
                    // page's accessibility frame over whatever covers it.
                    if isExpanded {
                        VStack(spacing: EhFabMetrics.miniGap) {
                            ForEach(visibleItems) { item in mini(item) }
                        }
                        .padding(.bottom, EhFabMetrics.primaryGap)
                        // Minis start from the primary's centre and fade in (FAST_SLOW);
                        // on expand they wait for the primary's morph first.
                        .transition(.offset(y: columnTravel).combined(with: .opacity))
                    }
                }
                .animation(columnAnimation, value: isExpanded)
                primary
            }
            .frame(width: EhFabMetrics.primarySize)
            .padding(EhFabMetrics.cornerMargin)
        }
    }

    /// Distance from the column's resting place to the primary's centre.
    private var columnTravel: CGFloat {
        let count = CGFloat(visibleItems.count)
        guard count > 0 else { return 0 }
        let column = count * EhFabMetrics.miniSize + (count - 1) * EhFabMetrics.miniGap
        return column / 2 + EhFabMetrics.primaryGap + EhFabMetrics.primarySize / 2
    }

    private var columnAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return isExpanded
            ? .timingCurve(0, 0, 0.2, 1, duration: EhFabMetrics.animation).delay(EhFabMetrics.animation)
            : .timingCurve(0.4, 0, 1, 1, duration: EhFabMetrics.animation)
    }

    private var primary: some View {
        Button {
            if let primaryAction { primaryAction() } else { setExpanded(!isExpanded) }
        } label: {
            // AddDeleteDrawable: + turns into × when expanded.
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 45 : 0))
                .foregroundStyle(EhColor.onAccentFill)
                .frame(width: EhFabMetrics.primarySize, height: EhFabMetrics.primarySize)
                .background(Circle().fill(EhColor.accentFill))
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isPrimaryHidden && !isExpanded ? 0 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: EhFabMetrics.animation), value: isPrimaryHidden)
        .animation(reduceMotion ? nil : .easeInOut(duration: EhFabMetrics.animation), value: isExpanded)
        .accessibilityLabel(isExpanded ? "收起操作" : primaryLabel)
        .accessibilityIdentifier("\(identifierPrefix)-primary")
    }

    private func mini(_ item: EhFabItem) -> some View {
        Button {
            item.action()
        } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 17, weight: .medium))
                .scaleEffect(x: item.mirrored ? -1 : 1, y: 1)
                .foregroundStyle(EhColor.onAccentFill)
                .frame(width: EhFabMetrics.miniSize, height: EhFabMetrics.miniSize)
                .background(Circle().fill(EhColor.accentFill))
                .shadow(color: .black.opacity(0.24), radius: 3, y: 1.5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .accessibilityIdentifier("\(identifierPrefix)-\(item.id)")
    }

    private func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
    }
}
