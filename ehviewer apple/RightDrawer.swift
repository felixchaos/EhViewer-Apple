import SwiftUI
#if os(iOS)
import UIKit
#endif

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
    @State private var session = DrawerDragSession()
    #if os(iOS)
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehFloatingTabBarOcclusion) private var tabBarOcclusion
    @State private var modalOwner = UUID()
    #endif
    /// What changed `isOpen` from inside the drawer (a drag, the scrim), for the device log.
    /// Any other change came from the page: its button, Back or a row.
    @State private var changeCause = DrawerChangeCause()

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
            // Keeps the shell's left drawer shut while this one is out.
            .ehWorkspaceRightDrawerShown(isOpen || session.isDragging)
            .onChange(of: isOpen && workspaceIsActive, initial: true) { _, covering in
                tabBarOcclusion?.setObscured(covering, owner: modalOwner)
            }
            .onDisappear { tabBarOcclusion?.setObscured(false, owner: modalOwner) }
            #endif
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                retireDrag()
                let width = EhWindowMetrics.rightDrawerWidth(in: size.width)
                if width != drawerWidth { drawerWidth = width }
            }
            .onChange(of: isOpen) { _, open in
                retireDrag()
                EhDiagnostics.log("right drawer \(open ? "opened" : "closed") by \(changeCause.take() ?? "page")")
            }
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
        let wasDragging = session.isDragging
        let next = session.receive(phase, from: source, id: id, allowed: allowed, isOpen: isOpen, width: drawerWidth)
        switch phase {
        case .begin(let distance):
            EhDiagnostics.log("right drawer drag begin: source=\(source) open=\(isOpen) allowed=\(allowed) "
                              + "taken=\(session.isDragging && !wasDragging) distance=\(Int(distance))")
        case .release(let distance, let projected) where wasDragging:
            EhDiagnostics.log("right drawer drag release: source=\(source) distance=\(Int(distance)) "
                              + "projected=\(Int(projected)) width=\(Int(drawerWidth)) "
                              + "settled=\((next ?? isOpen) ? "open" : "closed")")
        case .cancel where wasDragging && !session.isDragging:
            EhDiagnostics.log("right drawer drag cancelled: source=\(source)")
        default: break
        }
        if let next {
            changeCause.cause = "\(source) drag"
            isOpen = next
        }
    }

    private func retireDrag() {
        if session.isDragging { session.retire() }
    }

    private func close() {
        guard isOpen else { return }
        changeCause.cause = "scrim"
        withAnimation(Self.animation) { isOpen = false }
    }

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

/// A box, not view state: noting the cause must not run the page's body again.
private final class DrawerChangeCause {
    var cause: String?

    func take() -> String? {
        defer { cause = nil }
        return cause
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
                        let next = DrawerDragID.token(UUID())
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
        fileprivate lazy var pan: LeftwardDrawerDragGesture = {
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

        @objc private func changed(_ gesture: LeftwardDrawerDragGesture) {
            guard let phase = DrawerDragPhase(gesture.state, distance: gesture.distance) else { return }
            input?.receive(.native(ObjectIdentifier(gesture)), phase)
        }
    }
}

#endif
