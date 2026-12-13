import SwiftUI

extension View {
    /// Lays a card grid's vertical scroll view out across the horizontal safe area and keeps its
    /// content inside it as padding, as a RecyclerView pads its children by the window insets.
    /// Apply it to the `ScrollView`, and `ehCardGridSafeAreaContent()` to each of its children.
    ///
    /// Left to SwiftUI, the scroll view lays its content out inside the safe area, and scrolling
    /// to a card through `scrollPosition(id:)` or `ScrollViewReader` then also scrolls
    /// sideways: in a landscape phone (62 pt insets) naming a card outside the first column set
    /// the content offset to x -124, twice the inset, and the whole list sat 124 pt to the right,
    /// cut at the window's edge. Content that fills the scroll view's width has nothing to
    /// scroll to sideways.
    func ehCardGridSafeArea() -> some View {
        modifier(EhCardGridSafeArea())
    }

    /// Pads a card grid's scroll content by the horizontal safe area `ehCardGridSafeArea()`
    /// stopped the scroll view from applying.
    func ehCardGridSafeAreaContent() -> some View {
        modifier(EhCardGridSafeAreaContent())
    }
}

private struct EhCardGridSafeArea: ViewModifier {
    @State private var insets = EdgeInsets()

    func body(content: Content) -> some View {
        content
            .environment(\.ehCardGridHorizontalInsets, insets)
            .ignoresSafeArea(.container, edges: .horizontal)
            // The background keeps the safe area the scroll view now ignores, so it reads the
            // insets that the scroll view's frame overlaps.
            .background {
                Color.clear
                    .onGeometryChange(for: EdgeInsets.self, of: { $0.safeAreaInsets }) { insets = $0 }
            }
    }
}

private struct EhCardGridSafeAreaContent: ViewModifier {
    @Environment(\.ehCardGridHorizontalInsets) private var insets

    func body(content: Content) -> some View {
        content
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
    }
}

private extension EnvironmentValues {
    @Entry var ehCardGridHorizontalInsets = EdgeInsets()
}
