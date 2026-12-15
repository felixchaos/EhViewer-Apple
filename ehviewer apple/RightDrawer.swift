import SwiftUI

struct RightDrawerModifier<DrawerContent: View>: ViewModifier {
    @Binding var isOpen: Bool
    let allowsEdgeOpening: Bool
    var scope: AnyHashable? = nil
    let drawerContent: () -> DrawerContent

    @State private var drawerWidth: CGFloat = 0
    @State private var session = DrawerDragSession()
    #if os(iOS)
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehFloatingTabBarOcclusion) private var tabBarOcclusion
    @Environment(\.ehWorkspaceSceneCovered) private var sceneCovered
    @State private var modalOwner = UUID()
    #endif
    /// What changed `isOpen` from inside the drawer (a drag, the scrim), for the device log.
    /// Any other change came from the page: its button, Back or a row.
    @State private var changeCause = DrawerChangeCause()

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
            .onDisappear(perform: retireDrag)
    }

    @ViewBuilder private func openingInput(_ content: Content) -> some View {
        #if os(iOS)
        content.background {
            // Android opens the right drawer from the screen edge only (gallery-list.md §A).
            DrawerDragInput(name: "right drawer edge", region: .trailingEdge(30), enabled: canOpen) {
                receive($1, from: .trailingEdge, id: $0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #else
        content
        #endif
    }

    /// The scene leaves its drawer unlocked and nothing of the shell lies over it: with the left
    /// drawer out, DrawerLayout moves that one only.
    private var canOpen: Bool {
        #if os(iOS)
        !isOpen && allowsEdgeOpening && !sceneCovered
        #else
        !isOpen && allowsEdgeOpening
        #endif
    }

    private func receive(_ phase: DrawerDragPhase, from source: DrawerDragSource, id: DrawerDragID) {
        let allowed = !source.opens || canOpen
        switch phase {
        case .release(let distance) where session.isDragging:
            let settle = DrawerMotion.settle(shown: session.fraction(isOpen: isOpen), from: isOpen,
                                             to: session.settlesOpen(after: distance, isOpen: isOpen))
            withAnimation(settle) { update(phase, from: source, id: id, allowed: allowed) }
        case .cancel where session.isDragging:
            withAnimation(DrawerMotion.animation()) { update(phase, from: source, id: id, allowed: allowed) }
        default:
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
        case .release(let distance) where wasDragging:
            EhDiagnostics.log("right drawer drag release: source=\(source) distance=\(Int(distance)) "
                              + "width=\(Int(drawerWidth)) settled=\((next ?? isOpen) ? "open" : "closed")")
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
        withAnimation(DrawerMotion.animation()) { isOpen = false }
    }

    /// The page beside the open drawer. It takes the page's touches; on iOS its tap is
    /// `DrawerDragInput`'s, so a drag released over it does not also count as a tap.
    private var scrim: some View {
        #if os(iOS)
        Rectangle().fill(.clear).contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("关闭右侧抽屉")
            .accessibilityIdentifier("gallery-right-drawer-scrim")
            .accessibilityAction { close() }
        #else
        Button(action: close) {
            Rectangle().fill(.clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭右侧抽屉")
        .accessibilityIdentifier("gallery-right-drawer-scrim")
        #endif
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
                    scrim
                    Color.clear.frame(width: width).allowsHitTesting(false)
                }
                .ignoresSafeArea(edges: .vertical)
                #if os(iOS)
                // A rightward drag over the scrim or the drawer's 12 pt lip closes it; inside
                // the drawer its own pages take horizontal drags. A tap on the scrim closes it.
                // Not while a scene, a reader or the left drawer lies over this one: the window's
                // recognizers would take that surface's touches for the drawer under it.
                .background {
                    DrawerDragInput(name: "right drawer", rightward: true,
                                    region: .excludingTrailing(max(0, width - 12)),
                                    enabled: workspaceIsActive && !sceneCovered,
                                    tapRegion: .excludingTrailing(width), onTap: { close() }) {
                        receive($1, from: .rightDrawer, id: $0)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                #endif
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
                .offset(x: width * (1 - fraction))
                .allowsHitTesting(isOpen)
                .accessibilityElement(children: .contain)
                .accessibilityHidden(!isOpen)
                .accessibilityAction(.escape) { close() }
                .transition(.move(edge: .trailing))
            }

            #if os(macOS)
            if canOpen {
                DrawerDragTarget { receive($1, from: .trailingEdge, id: $0) }.frame(width: min(30, width))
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

#if os(macOS)
/// The trailing edge strip's drag on the Mac, a SwiftUI input adapter only; the drag model
/// decides. It also reports cancellation when SwiftUI supplies no onEnded.
private struct DrawerDragTarget: View {
    let input: DrawerTouchInput
    @GestureState private var isDragging = false
    @State private var id: DrawerDragID?

    var body: some View {
        Rectangle().fill(.clear)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($isDragging) { _, flag, _ in flag = true }
                .onChanged { value in
                    let x = -value.translation.width
                    if let id {
                        input(id, .move(max(0, x)))
                    } else if x > abs(value.translation.height) {
                        let next = DrawerDragID.token(UUID())
                        id = next
                        input(next, .begin(x))
                    }
                }
                .onEnded { value in
                    guard let id else { return }
                    input(id, .release(max(0, -value.translation.width)))
                    self.id = nil
                })
            .onChange(of: isDragging) { if !isDragging { cancel() } }
            .onDisappear(perform: cancel)
            .accessibilityHidden(true)
    }

    private func cancel() {
        guard let id else { return }
        input(id, .cancel)
        self.id = nil
    }
}
#endif

extension View {
    func rightDrawer<Content: View>(isOpen: Binding<Bool>, allowsEdgeOpening: Bool = true,
                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(RightDrawerModifier(isOpen: isOpen, allowsEdgeOpening: allowsEdgeOpening, drawerContent: content))
    }
}
