#if os(macOS)
import AppKit
import Testing
@testable import ehviewer_apple

@Suite struct ReaderArtworkWheelRoutingTests {
    private let image = CGRect(x: 0, y: 0, width: 900, height: 700)
    private let viewport = CGRect(x: 0, y: 0, width: 320, height: 260)
    private let bottom = CGRect(x: 0, y: 440, width: 320, height: 260)

    @Test func reachingTheEdgeDoesNotConvertAnInFlightPanToPaging() {
        var wheel = ReaderArtworkWheelRouting()
        #expect(wheel.route(delta: CGPoint(x: 0, y: -20), phase: .began, momentum: [],
                            precise: true, time: 1, document: image, visible: viewport, allowsPageTurn: true) == .native)
        #expect(wheel.route(delta: CGPoint(x: 0, y: -100), phase: .changed, momentum: [],
                            precise: true, time: 1.1, document: image, visible: bottom, allowsPageTurn: true) == .native)
        #expect(wheel.route(delta: .zero, phase: .ended, momentum: [],
                            precise: true, time: 1.2, document: image, visible: bottom, allowsPageTurn: true) == .native)
        #expect(wheel.route(delta: CGPoint(x: 0, y: -100), phase: [], momentum: .began,
                            precise: true, time: 1.25, document: image, visible: bottom, allowsPageTurn: true) == .native)
        #expect(wheel.route(delta: CGPoint(x: 0, y: -50), phase: .began, momentum: [],
                            precise: true, time: 1.5, document: image, visible: bottom, allowsPageTurn: true) == .turn(forward: true))
    }

    @Test func onePreciseSwipeDoesNotChainIntoTheNewPageOrMomentum() {
        var wheel = ReaderArtworkWheelRouting()
        #expect(wheel.route(delta: .zero, phase: .mayBegin, momentum: [],
                            precise: true, time: 1, document: image, visible: bottom, allowsPageTurn: true) == .native)
        #expect(wheel.route(delta: CGPoint(x: 0, y: -26), phase: .began, momentum: [],
                            precise: true, time: 1.02, document: image, visible: bottom, allowsPageTurn: true) == .consume)
        #expect(wheel.route(delta: CGPoint(x: 0, y: 10), phase: .changed, momentum: [],
                            precise: true, time: 1.04, document: image, visible: bottom, allowsPageTurn: true) == .consume)
        #expect(wheel.route(delta: CGPoint(x: 0, y: -25), phase: .changed, momentum: [],
                            precise: true, time: 1.08, document: image, visible: bottom, allowsPageTurn: true) == .turn(forward: true))
        for phase in [NSEvent.Phase.changed, .ended] {
            #expect(wheel.route(delta: CGPoint(x: 0, y: -90), phase: phase, momentum: [],
                                precise: true, time: 1.1, document: viewport, visible: viewport, allowsPageTurn: true) == .consume)
        }
        #expect(wheel.route(delta: CGPoint(x: 0, y: -90), phase: [], momentum: .began,
                            precise: true, time: 1.14, document: viewport, visible: viewport, allowsPageTurn: true) == .consume)
        #expect(wheel.route(delta: CGPoint(x: 0, y: 61), phase: .began, momentum: [],
                            precise: true, time: 1.5, document: viewport, visible: viewport, allowsPageTurn: true) == .turn(forward: false))
    }

    @Test func losingInputOwnershipOrCancellingDiscardsPendingPageMotion() {
        var wheel = ReaderArtworkWheelRouting()
        func send(_ delta: CGFloat, phase: NSEvent.Phase, allowed: Bool = true,
                  momentum: NSEvent.Phase = []) -> ReaderArtworkWheelRouting.Action {
            wheel.route(delta: CGPoint(x: 0, y: delta), phase: phase, momentum: momentum,
                        precise: true, time: 1, document: viewport, visible: viewport, allowsPageTurn: allowed)
        }

        #expect(send(-25, phase: .began) == .consume)
        #expect(send(-100, phase: .changed, allowed: false) == .consume)
        #expect(send(-100, phase: .changed) == .consume)
        #expect(send(-25, phase: .began) == .consume)
        #expect(send(-100, phase: .cancelled) == .consume)
        #expect(send(-100, phase: [], momentum: .began) == .consume)

        // A viewport mounted during a gesture must not turn on its tail.
        wheel = ReaderArtworkWheelRouting()
        #expect(send(-100, phase: .changed) == .native)
        #expect(send(-45, phase: .began) == .turn(forward: true))
    }

    @Test func notchedWheelAndUnphasedPreciseDevicesRespectTheAxisAndBurst() {
        var wheel = ReaderArtworkWheelRouting()
        func send(_ x: CGFloat, _ y: CGFloat, time: TimeInterval, precise: Bool = false) -> ReaderArtworkWheelRouting.Action {
            wheel.route(delta: CGPoint(x: x, y: y), phase: [], momentum: [], precise: precise, time: time,
                        document: viewport, visible: viewport, allowsPageTurn: true)
        }
        #expect(send(4, -1, time: 1) == .native)
        #expect(send(0, -1, time: 1.1) == .native) // Started as a horizontal movement.
        #expect(send(0, -1, time: 1.5) == .turn(forward: true))
        #expect(send(0, -8, time: 1.6) == .consume)
        #expect(send(0, 1, time: 2) == .turn(forward: false))
        #expect(send(0, 22, time: 2.5, precise: true) == .consume)
        #expect(send(0, 18, time: 2.6, precise: true) == .turn(forward: false))
    }
}
#endif
