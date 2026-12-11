import SwiftUI

extension View {
    /// Keeps the reached cards on screen when a width change reflows a card grid's columns, as a
    /// RecyclerView keeps its anchor child: the card `position` names returns to the grid's
    /// scroll-position anchor, and a grid scrolled to its end stays at its end. `position` is the
    /// grid's `scrollPosition(id:anchor:)` binding, `width` the width its columns are computed
    /// from, and `lastID` its last card.
    func ehReflowAnchor(_ position: Binding<Int64?>, width: CGFloat, lastID: Int64?) -> some View {
        modifier(EhReflowAnchor(position: position, width: width, lastID: lastID))
    }
}

private struct EhReflowAnchor: ViewModifier {
    @Binding var position: Int64?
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
            .onChange(of: position) { _, id in
                if !isReflowing { kept = id }
            }
            .onChange(of: width, initial: true) { _, new in
                let restore = keptAtEnd ? lastID : kept
                let wasSettled = keptWidth != nil
                keptWidth = new
                // The new columns are laid out by the next turn: scroll back then, and take
                // positions again. A binding set to its own value does not scroll, so it is
                // cleared first.
                if wasSettled, restore != nil { position = nil }
                DispatchQueue.main.async {
                    if wasSettled, let restore { position = restore }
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
