import SwiftUI

/// The card at the top of a card grid, as `scrollPosition(id:)` reports it: SwiftUI writes it on
/// every row the scroll crosses. The page that owns the grid holds this reference and never reads
/// `id` or builds a binding to it (a `Binding` passed as a view input is read when SwiftUI
/// compares inputs, which makes the view that built it depend on every write). Only
/// `ehScrollAnchor` binds it, in its own body; other writers set `id`.
@MainActor @Observable
final class EhScrollAnchor {
    var id: Int64?
}

extension View {
    /// Binds a card grid's scroll position to `anchor` and keeps the reached cards on screen when
    /// a width change reflows its columns, as a RecyclerView keeps its anchor child: the card the
    /// anchor names returns to the top, and a grid scrolled to its end stays at its end. `width`
    /// is the width the columns are computed from, `lastID` the grid's last card.
    func ehScrollAnchor(_ anchor: EhScrollAnchor, width: CGFloat, lastID: Int64?) -> some View {
        modifier(EhScrollAnchorModifier(anchor: anchor, width: width, lastID: lastID))
    }
}

/// Re-evaluated on every crossed row (it reads `anchor.id`); it only re-applies its modifiers to
/// `content`.
private struct EhScrollAnchorModifier: ViewModifier {
    let anchor: EhScrollAnchor
    let width: CGFloat
    let lastID: Int64?

    /// The position before the reflow. A resize reaches the scroll view first and the columns a
    /// pass later; what SwiftUI reports in between belongs to neither layout, so nothing is taken
    /// while the scroll view's width differs from the width the position was taken at.
    @State private var kept: Int64?
    @State private var keptAtEnd = false
    @State private var keptWidth: CGFloat?
    @State private var settledScrollWidth: CGFloat?
    @State private var scrollWidth: CGFloat?

    private var isReflowing: Bool { scrollWidth != settledScrollWidth || width != keptWidth }

    func body(content: Content) -> some View {
        tracked(content)
            .scrollPosition(id: Bindable(anchor).id, anchor: .top)
            .onChange(of: anchor.id) { _, id in
                if !isReflowing { kept = id }
            }
            .onChange(of: width, initial: true) { _, new in
                let restore = keptAtEnd ? lastID : kept
                let wasSettled = keptWidth != nil
                keptWidth = new
                // The new columns are laid out by the next turn: scroll back then, and take
                // positions again. A position set to its own value does not scroll, so it is
                // cleared first.
                if wasSettled, restore != nil { anchor.id = nil }
                DispatchQueue.main.async {
                    if wasSettled, let restore { anchor.id = restore }
                    settledScrollWidth = scrollWidth
                }
            }
    }

    private struct Sample: Equatable {
        var width: CGFloat
        var atEnd: Bool
    }

    @ViewBuilder private func tracked(_ content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollGeometryChange(for: Sample.self) { geometry in
                Sample(width: geometry.containerSize.width,
                       atEnd: geometry.contentSize.height > geometry.containerSize.height
                           && geometry.contentOffset.y + geometry.containerSize.height
                               >= geometry.contentSize.height + geometry.contentInsets.bottom - 2)
            } action: { _, sample in
                scrollWidth = sample.width
                let settled = settledScrollWidth ?? sample.width
                if settledScrollWidth == nil { settledScrollWidth = settled }
                if sample.width == settled, width == keptWidth { keptAtEnd = sample.atEnd }
            }
        } else {
            content
        }
    }
}
