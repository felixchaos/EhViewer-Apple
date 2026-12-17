#if os(iOS)
import SwiftUI
import UIKit

/// The left drawer's finger drag. EhDrawerLayout extends `com.hippo.drawerlayout.DrawerLayout`,
/// whose drawer follows the finger and settles open or closed on release. Here the shell's leading
/// edge strip opens it and a leftward drag over the open drawer closes it.
///
/// The drag's progress changes on every frame, and only `LeftDrawerSlide` and `LeftDrawerFade`
/// read it. The shell and `LeftDrawerLayer` read `isDragging`, which changes once when a drag
/// begins and once when it ends.
@MainActor @Observable
final class LeftDrawerDrag {
    private(set) var isDragging = false
    private var session = DrawerDragSession()

    /// How far the drag in flight has travelled.
    var distance: CGFloat? { session.distance }

    func fraction(isOpen: Bool) -> CGFloat { session.fraction(isOpen: isOpen) }

    func settlesOpen(after distance: CGFloat, isOpen: Bool) -> Bool {
        session.settlesOpen(after: distance, isOpen: isOpen)
    }

    /// Returns the new visibility only after a valid release (`DrawerDragSession`).
    func receive(_ phase: DrawerDragPhase, from source: DrawerDragSource, id: DrawerDragID,
                 allowed: Bool, isOpen: Bool, width: CGFloat) -> Bool? {
        let next = session.receive(phase, from: source, id: id, allowed: allowed, isOpen: isOpen, width: width)
        syncDragging()
        return next
    }

    func retire() {
        guard session.isDragging else { return }
        session.retire()
        syncDragging()
    }

    private func syncDragging() {
        if isDragging != session.isDragging { isDragging = session.isDragging }
    }
}

/// MainActivity's left drawer in EhDrawerLayout: the panel over the scenes and DrawerLayout's
/// ShadowView beside it, black at `lerp(0, 0x99, slide)`. Tapping beside the drawer closes it, and
/// a leftward drag anywhere over the open drawer takes it along (DrawerLayout.onInterceptTouchEvent
/// intercepts a horizontal drag before the drawer's rows see it).
///
/// A closed drawer leaves the hierarchy: XCTest lists every SwiftUI element that is there, hidden
/// or not, and hit-tests it, so parked off-screen it would still be listed over the scene and take
/// XCTest's hits from the scene's controls. The panel's inputs stay equal across the shell's passes
/// (`NavigationDrawerPanel`).
struct LeftDrawerLayer<Panel: View, Presence: View>: View {
    let drag: LeftDrawerDrag
    let isOpen: Bool
    let width: CGFloat
    /// False while a reader, settings or a drawer activity lies over the window, the open drawer
    /// included: its touches are not the drawer's.
    let takesTouches: Bool
    /// The window's top inset and the drawer's leading edge in the window, measured on the scrim,
    /// which spans the window and does not slide. Each opening reports them again; the shell keeps
    /// the last ones, so only a change of the window changes its state.
    let onGeometry: (_ topInset: CGFloat, _ leadingEdge: CGFloat) -> Void
    let onScrimTap: () -> Void
    let onEscape: () -> Void
    let onCloseDrag: (DrawerDragID, DrawerDragPhase) -> Void
    @ViewBuilder let panel: () -> Panel
    /// What runs while the drawer is out, open or dragged: it appears when the drawer comes out
    /// and goes when it is all the way in.
    @ViewBuilder let presence: () -> Presence

    var body: some View {
        let isPresent = isOpen || drag.isDragging
        ZStack(alignment: .leading) {
            if isPresent {
                // DrawerLayout DEFAULT_SCRIM_COLOR 0x99000000 at full slide.
                Color.black.opacity(0.6).ignoresSafeArea()
                    .modifier(LeftDrawerFade(drag: drag, isOpen: isOpen))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .onGeometryChange(for: LeftDrawerGeometry.self, of: {
                        LeftDrawerGeometry(topInset: $0.safeAreaInsets.top,
                                 leadingEdge: $0.frame(in: .global).minX + $0.safeAreaInsets.leading)
                    }) { onGeometry($0.topInset, $0.leadingEdge) }
                    .background { presence() }
                    .transition(.opacity)
            }
            if isOpen {
                HStack(spacing: 0) {
                    Color.clear.frame(width: width).allowsHitTesting(false)
                    // Takes the scene's touches; its tap is DrawerDragInput's (see there).
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .accessibilityElement()
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Close Navigation Menu")
                        .accessibilityIdentifier("android-navigation-scrim")
                        .accessibilityAction(.default, onScrimTap)
                        .accessibilityAction(.escape, onEscape)
                }
            }
            if isPresent {
                panel()
                    .frame(width: width)
                    .modifier(LeftDrawerSlide(drag: drag, isOpen: isOpen, width: width))
                    .accessibilityAction(.escape, onEscape)
                    .transition(.move(edge: .leading))
            }
        }
        .background {
            if isOpen {
                // A leftward drag anywhere over the open drawer or its scrim; a tap on the scrim.
                DrawerDragInput(name: "left drawer", region: .whole, enabled: takesTouches,
                                tapRegion: .excludingLeading(width), onTap: onScrimTap, input: onCloseDrag)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

private nonisolated struct LeftDrawerGeometry: Equatable, Sendable {
    var topInset: CGFloat
    var leadingEdge: CGFloat
}

/// Moves the panel with the drag (DrawerLayout moves its child with offsetLeftAndRight). A visual
/// effect, so the panel keeps its layout and its safe area: no frame of a drag lays the panel out
/// or runs its body, only this modifier's.
private struct LeftDrawerSlide: ViewModifier {
    let drag: LeftDrawerDrag
    let isOpen: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        let shown = drag.fraction(isOpen: isOpen)
        content.visualEffect { [shown, width] effect, _ in effect.offset(x: -width * (1 - shown)) }
    }
}

/// Dims the scrim with the slide (ShadowView.setPercent).
private struct LeftDrawerFade: ViewModifier {
    let drag: LeftDrawerDrag
    let isOpen: Bool

    func body(content: Content) -> some View {
        content.opacity(Double(drag.fraction(isOpen: isOpen)))
    }
}

#endif
