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

enum LeftDrawerMotion {
    /// DrawerLayout.startAnimation: LinearOutSlowInInterpolator, 300 ms (ANIMATE_TIME) for the
    /// drawer's whole width and that share of it for a drawer already partly out. A drawer
    /// going back to where the drag found it takes the full 300 ms (`staticDuration`).
    static func animation(travel: CGFloat = 1) -> Animation {
        .timingCurve(0, 0, 0.2, 1, duration: 0.3 * min(1, max(0.05, travel)))
    }
}

/// MainActivity's left drawer in EhDrawerLayout: the panel over the scenes and DrawerLayout's
/// ShadowView beside it, black at `lerp(0, 0x99, slide)`. Tapping beside the drawer closes it, and
/// a leftward drag anywhere over the open drawer takes it along (DrawerLayout.onInterceptTouchEvent
/// intercepts a horizontal drag before the drawer's rows see it).
struct LeftDrawerLayer<Panel: View>: View {
    let drag: LeftDrawerDrag
    let isOpen: Bool
    let width: CGFloat
    /// The window's top inset and the drawer's leading edge in the window, measured on the scrim,
    /// which spans the window and does not slide.
    let onGeometry: (_ topInset: CGFloat, _ leadingEdge: CGFloat) -> Void
    let onScrimTap: () -> Void
    let onEscape: () -> Void
    let onCloseDrag: (DrawerDragID, DrawerDragPhase) -> Void
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        // A closed drawer leaves the hierarchy: parked off-screen it would still be listed
        // for accessibility over the scene.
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
                    .transition(.opacity)
            }
            if isOpen {
                HStack(spacing: 0) {
                    Color.clear.frame(width: width).allowsHitTesting(false)
                    Button(action: onScrimTap) {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Navigation Menu")
                    .accessibilityIdentifier("android-navigation-scrim")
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
                LeftDrawerCloseDragInput(input: onCloseDrag)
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

/// Moves the panel with the drag. A modifier, so a frame of the drag re-runs this body only, not
/// the panel's.
private struct LeftDrawerSlide: ViewModifier {
    let drag: LeftDrawerDrag
    let isOpen: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: -width * (1 - drag.fraction(isOpen: isOpen)))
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

/// The open drawer's closing drag. The anchor lies in the layer's background and takes no touch
/// itself (on iPadOS 17 a representable over content takes every touch its UIView refuses); the
/// recognizer goes on the window and receives only touches inside the layer.
private struct LeftDrawerCloseDragInput: UIViewRepresentable {
    let input: (DrawerDragID, DrawerDragPhase) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.input = input
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor final class Anchor: UIView, UIGestureRecognizerDelegate {
        var input: ((DrawerDragID, DrawerDragPhase) -> Void)?
        private lazy var drag: LeftwardDrawerDragGesture = {
            let recognizer = LeftwardDrawerDragGesture(target: self, action: #selector(changed(_:)))
            recognizer.delegate = self
            return recognizer
        }()

        override init(frame: CGRect = .zero) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        func attach() {
            guard let window else { detach(); return }
            guard drag.view !== window else { return }
            detach()
            window.addGestureRecognizer(drag)
        }

        func detach() {
            guard let view = drag.view else { return }
            // A recognizer taken off its view sends nothing more: end its drag here.
            if drag.state == .began || drag.state == .changed {
                input?(.native(ObjectIdentifier(drag)), .cancel)
            }
            view.removeGestureRecognizer(drag)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window else { return false }
            return convert(bounds, to: window).contains(touch.location(in: window))
        }

        /// The drawer's own list scrolls vertically only once the drag has turned out vertical.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc private func changed(_ gesture: LeftwardDrawerDragGesture) {
            guard let phase = DrawerDragPhase(gesture.state, distance: gesture.distance) else { return }
            input?(.native(ObjectIdentifier(gesture)), phase)
        }
    }
}
#endif
