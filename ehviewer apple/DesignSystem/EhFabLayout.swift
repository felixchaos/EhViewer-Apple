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
    enum Icon {
        case symbol(String)
        /// An asset converted from the Android drawable the FAB shows.
        case drawable(String)
    }

    let id: String
    let icon: Icon
    let label: String
    /// Android draws the "random from this page" icon mirrored (scaleX = -1).
    var mirrored = false
    var isHidden = false
    let action: () -> Void

    init(id: String, symbol: String, label: String, mirrored: Bool = false, isHidden: Bool = false,
         action: @escaping () -> Void) {
        self.init(id: id, icon: .symbol(symbol), label: label, mirrored: mirrored, isHidden: isHidden, action: action)
    }

    init(id: String, drawable: String, label: String, mirrored: Bool = false, isHidden: Bool = false,
         action: @escaping () -> Void) {
        self.init(id: id, icon: .drawable(drawable), label: label, mirrored: mirrored, isHidden: isHidden, action: action)
    }

    private init(id: String, icon: Icon, label: String, mirrored: Bool, isHidden: Bool,
                 action: @escaping () -> Void) {
        self.id = id
        self.icon = icon
        self.label = label
        self.mirrored = mirrored
        self.isHidden = isHidden
        self.action = action
    }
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
    /// A mini's icon: Material's FAB tints it `colorOnSecondary`, black in every
    /// Android theme (shots light/09, dark/03), whatever the drawable's own fill.
    static let miniIcon = EhRole(0xFF000000)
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
    /// FabLayout.setAutoCancel: a tap outside the buttons collapses the column.
    /// Favorites selection and Downloads turn it off.
    var autoCancel = true
    /// Distance from the trailing and bottom edges (`corner_fab_margin` unless the page sets its own;
    /// Downloads uses 3dp / 70dp).
    var trailingInset: CGFloat = EhFabMetrics.cornerMargin
    var bottomInset: CGFloat = EhFabMetrics.cornerMargin

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleItems: [EhFabItem] { items.filter { !$0.isHidden } }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Auto-cancel: while expanded, a tap anywhere outside the buttons
            // collapses the column (FabLayout.setAutoCancel). No scrim.
            if isExpanded && autoCancel {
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
                        EhFabColumnLayout {
                            ForEach(visibleItems) { item in mini(item) }
                        }
                        .padding(.top, EhFabMetrics.cornerMargin)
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
            .padding(.trailing, trailingInset)
            .padding(.bottom, bottomInset)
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
                // `iconColor` on `widgetColorThemePrimary`.
                .foregroundStyle(EhColor.fabIcon)
                .frame(width: EhFabMetrics.primarySize, height: EhFabMetrics.primarySize)
                .background(Circle().fill(EhColor.fabMain))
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
            miniIcon(item.icon)
                .scaleEffect(x: item.mirrored ? -1 : 1, y: 1)
                .foregroundStyle(EhFabMetrics.miniIcon)
                .frame(width: EhFabMetrics.miniSize, height: EhFabMetrics.miniSize)
                .background(Circle().fill(EhColor.fabMini))
                .shadow(color: .black.opacity(0.24), radius: 3, y: 1.5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .accessibilityIdentifier("\(identifierPrefix)-\(item.id)")
    }

    @ViewBuilder
    private func miniIcon(_ icon: EhFabItem.Icon) -> some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 17, weight: .medium))
        case .drawable(let name):
            Image(name).resizable().frame(width: 24, height: 24)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
    }
}

/// FabLayout's column: the minis stack up from the primary, the first item on top. Android keeps
/// stacking past the top edge, which leaves the first minis out of reach on a landscape phone;
/// here a column that runs out of height continues in another column to its left. When the
/// column fits (portrait, or any iPad) the layout is Android's.
struct EhFabColumnLayout: Layout {
    private var size: CGFloat { EhFabMetrics.miniSize }
    private var gap: CGFloat { EhFabMetrics.miniGap }

    private func perColumn(_ count: Int, height: CGFloat?) -> Int {
        guard let height, height.isFinite else { return max(1, count) }
        return max(1, min(count, Int((height + gap) / (size + gap))))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = perColumn(subviews.count, height: proposal.height)
        let shown = min(rows, subviews.count)
        // Extra columns are placed left of the bounds, so the primary stays where it is.
        return CGSize(width: size, height: shown == 0 ? 0 : CGFloat(shown) * size + CGFloat(shown - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = perColumn(subviews.count, height: proposal.height)
        for (index, subview) in subviews.reversed().enumerated() {
            let column = CGFloat(index / rows), row = CGFloat(index % rows)
            let point = CGPoint(x: bounds.midX - column * (size + gap),
                                y: bounds.maxY - row * (size + gap) - size / 2)
            subview.place(at: point, anchor: .center, proposal: ProposedViewSize(width: size, height: size))
        }
    }
}
