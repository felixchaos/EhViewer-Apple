import SwiftUI
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

enum DrawerDragSource: Equatable {
    case content, trailingEdge, drawerLip, backScrim

    var opens: Bool { self == .content || self == .trailingEdge }

    func settles(distance: CGFloat, projected: CGFloat, width: CGFloat) -> Bool {
        switch self {
        case .content: distance >= width * 0.1
        case .trailingEdge, .drawerLip: distance > width * 0.3 || projected > 200
        case .backScrim: distance >= 80
        }
    }
}

enum DrawerDragID: Equatable {
    case native(ObjectIdentifier)
    case swiftUI(UUID)
}

enum DrawerDragPhase {
    case begin(CGFloat), move(CGFloat), release(CGFloat, projected: CGFloat), cancel
}

/// The only owner of transient progress and the only decision about a drag
/// changing visibility. A stale move/release cannot begin a new transaction.
struct RightDrawerDragSession {
    private struct Drag {
        let id: DrawerDragID
        let source: DrawerDragSource
        let width: CGFloat
        var distance: CGFloat
    }

    private var drag: Drag?

    var isDragging: Bool { drag != nil }

    mutating func retire() { drag = nil }

    func fraction(isOpen: Bool) -> CGFloat {
        guard let drag, drag.source.opens != isOpen, drag.source != .backScrim else {
            return isOpen ? 1 : 0
        }
        let traveled = min(1, max(0, drag.distance / drag.width))
        return isOpen ? 1 - traveled : traveled
    }

    /// Returns the new visibility only after a valid release.
    mutating func receive(_ phase: DrawerDragPhase, from source: DrawerDragSource,
                          id: DrawerDragID, allowed: Bool, isOpen: Bool, width: CGFloat) -> Bool? {
        if case let .begin(distance) = phase {
            guard drag == nil, allowed, source.opens != isOpen, width > 0 else { return nil }
            drag = Drag(id: id, source: source, width: width, distance: distance)
            return nil
        }
        guard let active = drag, active.id == id, active.source == source else { return nil }
        guard allowed, source.opens != isOpen, active.width == width else { retire(); return nil }
        switch phase {
        case .begin: break
        case let .move(distance): drag?.distance = distance
        case let .release(distance, projected):
            retire()
            if source.settles(distance: distance, projected: projected, width: width) { return source.opens }
        case .cancel: retire()
        }
        return nil
    }
}

typealias DrawerTouchInput = @MainActor @Sendable (DrawerDragID, DrawerDragPhase) -> Void

#if os(iOS)
private struct DrawerTouchDelivery: Sendable {
    let receive: DrawerTouchInput
}

private struct DrawerTouchInputKey: EnvironmentKey {
    static let defaultValue: DrawerTouchDelivery? = nil
}

private extension EnvironmentValues {
    var galleryDrawerTouchInput: DrawerTouchDelivery? {
        get { self[DrawerTouchInputKey.self] }
        set { self[DrawerTouchInputKey.self] = newValue }
    }
}
#endif

struct RightDrawerModifier<DrawerContent: View>: ViewModifier {
    @Binding var isOpen: Bool
    let allowsEdgeOpening: Bool
    var allowsContentOpening = false
    var scope: AnyHashable? = nil
    let drawerContent: () -> DrawerContent

    @State private var drawerWidth: CGFloat = 0
    @State private var session = RightDrawerDragSession()
    #if os(iOS)
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehFloatingTabBarOcclusion) private var tabBarOcclusion
    @State private var modalOwner = UUID()
    #endif

    private static var animation: Animation { .spring(response: 0.3, dampingFraction: 0.85) }

    func body(content: Content) -> some View {
        openingInput(content)
            // No GeometryReader here: a closed drawer must add nothing over the page,
            // or that full-size reader takes accessibility hit-testing from the rows.
            .overlay(alignment: .trailing) {
                drawer(width: drawerWidth)
                    // SwiftUI orders a scene's elements by position, and VoiceOver and XCTest
                    // hit-test the last one under a point: the page's list, which starts lower,
                    // came after the drawer and took its taps. An open drawer is the page's only
                    // accessible layer, as Android's DrawerLayout hides the content behind it.
                    .accessibilityElement(children: .contain)
                    .accessibilitySortPriority(-1)
                    .accessibilityAddTraits(isOpen ? .isModal : [])
            }
            #if os(iOS)
            .onChange(of: isOpen && workspaceIsActive, initial: true) { _, covering in
                tabBarOcclusion?.setObscured(covering, owner: modalOwner)
            }
            .onDisappear { tabBarOcclusion?.setObscured(false, owner: modalOwner) }
            #endif
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                retireDrag()
                let width = ResponsiveLayout.quickSearchDrawerWidth(in: size.width)
                if width != drawerWidth { drawerWidth = width }
            }
            .onChange(of: isOpen) { retireDrag() }
            .onChange(of: scope) { retireDrag() }
            .onChange(of: allowsEdgeOpening) { retireDrag() }
            .onChange(of: allowsContentOpening) { retireDrag() }
            .onDisappear(perform: retireDrag)
    }

    @ViewBuilder private func openingInput(_ content: Content) -> some View {
        #if os(iOS)
        if allowsContentOpening {
            content.environment(\.galleryDrawerTouchInput,
                allowsEdgeOpening && !isOpen
                    ? DrawerTouchDelivery { receive($1, from: .content, id: $0) }
                    : nil)
        } else {
            content
                .environment(\.galleryDrawerTouchInput, nil)
                .background {
                    ReaderLegacyEdgePan(leading: false, edgeWidth: 30,
                                        enabled: !isOpen && allowsEdgeOpening,
                                        limitsToWindowSafeArea: true) { pan in
                        let distance = max(0, -pan.translation(in: pan.view).x)
                        let projected = distance - pan.velocity(in: pan.view).x * 0.2
                        guard let phase = DrawerDragPhase(pan.state, distance: distance,
                                                         projected: projected) else { return }
                        receive(phase, from: .trailingEdge, id: .native(ObjectIdentifier(pan)))
                    }
                    .allowsHitTesting(false)
                }
        }
        #else
        content
        #endif
    }

    private func receive(_ phase: DrawerDragPhase, from source: DrawerDragSource, id: DrawerDragID) {
        let allowed = !source.opens || (allowsEdgeOpening && (allowsContentOpening == (source == .content)))
        switch phase {
        case .release, .cancel:
            withAnimation(Self.animation) { update(phase, from: source, id: id, allowed: allowed) }
        case .begin, .move:
            update(phase, from: source, id: id, allowed: allowed)
        }
    }

    private func update(_ phase: DrawerDragPhase, from source: DrawerDragSource, id: DrawerDragID, allowed: Bool) {
        if let next = session.receive(phase, from: source, id: id, allowed: allowed,
                                      isOpen: isOpen, width: drawerWidth) { isOpen = next }
    }

    private func retireDrag() {
        if session.isDragging { session.retire() }
    }

    private func close() { withAnimation(Self.animation) { isOpen = false } }

    private func dragTarget(_ source: DrawerDragSource) -> some View {
        DrawerDragTarget(source: source) { receive($1, from: source, id: $0) }
    }

    private func drawer(width: CGFloat) -> some View {
        let fraction = session.fraction(isOpen: isOpen)
        // A closed drawer leaves the hierarchy: parked off-screen it would still sit
        // above the page for accessibility hit-testing.
        let isPresent = isOpen || fraction > 0
        return ZStack(alignment: .trailing) {
            if isPresent {
                // DrawerLayout DEFAULT_SCRIM_COLOR 0x99000000.
                Color.black.opacity(Double(fraction * 0.6))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if isOpen {
                HStack(spacing: 0) {
                    Button(action: close) {
                        Rectangle().fill(.clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭右侧抽屉")
                    .accessibilityIdentifier("gallery-right-drawer-scrim")
                    .overlay(alignment: .leading) { dragTarget(.backScrim).frame(width: 24) }
                    Color.clear.frame(width: width).allowsHitTesting(false)
                }
                .ignoresSafeArea(edges: .vertical)
            }

            if isPresent {
                drawerContent()
                .frame(width: width)
                .frame(maxHeight: .infinity, alignment: .top)
                // EhDrawerView: a flat `windowBackground` panel; the status bar stays
                // `colorPrimaryDark` above it.
                // The elevation shadow belongs to the panel, not to every row's text.
                .background {
                    EhColor.windowBackground
                        .shadow(color: .black.opacity(fraction > 1.0 / 6 ? 0.15 : 0), radius: 8, x: -3)
                }
                #if os(iOS)
                .overlay(alignment: .top) { EhStatusBarStrip() }
                #endif
                .overlay(alignment: .leading) {
                    if isOpen { dragTarget(.drawerLip).frame(width: 12) }
                }
                .offset(x: width * (1 - fraction))
                .allowsHitTesting(isOpen)
                .accessibilityElement(children: .contain)
                .accessibilityHidden(!isOpen)
                .accessibilityAction(.escape) { close() }
                .transition(.move(edge: .trailing))
            }

            #if os(macOS)
            if !isOpen && allowsEdgeOpening {
                dragTarget(.trailingEdge).frame(width: min(30, width))
            }
            #endif
        }
    }
}

/// A SwiftUI input adapter only; release thresholds and offsets are not view
/// state. It also reports cancellation when SwiftUI supplies no onEnded.
private struct DrawerDragTarget: View {
    let source: DrawerDragSource
    let input: DrawerTouchInput
    @GestureState private var isDragging = false
    @State private var id: DrawerDragID?

    var body: some View {
        Rectangle().fill(.clear)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: source == .trailingEdge ? 5 : 12, coordinateSpace: .global)
                .updating($isDragging) { _, flag, _ in flag = true }
                .onChanged { value in
                    let x = directed(value.translation.width)
                    let y = abs(value.translation.height)
                    if let id {
                        input(id, .move(max(0, x)))
                    } else if x > y {
                        let next = DrawerDragID.swiftUI(UUID())
                        id = next
                        input(next, .begin(x))
                    }
                }
                .onEnded { value in
                    guard let id else { return }
                    let x = directed(value.translation.width)
                    let y = abs(value.translation.height)
                    if source == .backScrim && x <= y * 1.6 {
                        input(id, .cancel)
                    } else {
                        input(id, .release(max(0, x), projected: directed(value.predictedEndTranslation.width)))
                    }
                    self.id = nil
                })
            .onChange(of: isDragging) { if !isDragging { cancel() } }
            .onDisappear(perform: cancel)
            .accessibilityHidden(true)
    }

    private func directed(_ x: CGFloat) -> CGFloat { source.opens ? -x : x }

    private func cancel() {
        guard let id else { return }
        input(id, .cancel)
        self.id = nil
    }
}

extension View {
    func rightDrawer<Content: View>(isOpen: Binding<Bool>, allowsEdgeOpening: Bool = true,
                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(RightDrawerModifier(isOpen: isOpen, allowsEdgeOpening: allowsEdgeOpening, drawerContent: content))
    }
}

#if os(iOS)
private extension DrawerDragPhase {
    init?(_ state: UIGestureRecognizer.State, distance: CGFloat, projected: CGFloat = 0) {
        switch state {
        case .began: self = .begin(distance)
        case .changed: self = .move(distance)
        case .ended: self = .release(distance, projected: projected)
        case .failed, .cancelled: self = .cancel
        default: return nil
        }
    }
}

/// Install on this waterfall's own scroll view, not on the window or a
/// SwiftUI hosting ancestor. This is also available on iPadOS 17.
struct GalleryDrawerContentInput: UIViewRepresentable {
    @Environment(\.galleryDrawerTouchInput) private var input

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ anchor: Anchor, context: Context) {
        if anchor.pan.isEnabled != (input != nil) { anchor.pan.isEnabled = input != nil }
        anchor.input = input
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.detach() }

    @MainActor final class Anchor: UIView, UIGestureRecognizerDelegate {
        fileprivate var input: DrawerTouchDelivery?
        fileprivate lazy var pan: GalleryContentDrawerGesture = {
            let recognizer = GalleryContentDrawerGesture(target: self, action: #selector(changed(_:)))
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

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        func attach() {
            guard window != nil else { detach(); return }
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    if pan.view !== scroll {
                        detach()
                        scroll.addGestureRecognizer(pan)
                    }
                    return
                }
                parent = view.superview
            }
            detach()
        }

        func detach() {
            guard let target = pan.view else { return }
            input?.receive(.native(ObjectIdentifier(pan)), .cancel)
            target.removeGestureRecognizer(pan)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = gesture.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc private func changed(_ gesture: GalleryContentDrawerGesture) {
            guard let phase = DrawerDragPhase(gesture.state, distance: gesture.distance) else { return }
            input?.receive(.native(ObjectIdentifier(gesture)), phase)
        }
    }
}

@MainActor
private final class GalleryContentDrawerGesture: UIGestureRecognizer {
    private weak var tracked: UITouch?
    private var start = CGPoint.zero
    private(set) var distance: CGFloat = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        tracked = touch
        start = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let point = tracked.location(in: view)
        let x = start.x - point.x, y = abs(point.y - start.y)
        distance = max(0, x)
        if state == .possible {
            guard max(abs(x), y) >= 8 else { return }
            state = x > y ? .began : .failed
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        distance = max(0, start.x - tracked.location(in: view).x)
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        tracked = nil
        distance = 0
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

#endif
