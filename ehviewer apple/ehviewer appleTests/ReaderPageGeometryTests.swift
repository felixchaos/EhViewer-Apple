//
//  ReaderPageGeometryTests.swift
//  ehviewer appleTests
//
//  The reader's page placement and zoom follow Android glgallery.ImageView
//  (docs/android-spec/reader.md C.2, C.3, D.2).
//

import CoreGraphics
import Testing
@testable import ehviewer_apple

struct ReaderPageGeometryTests {
    /// A 1000×1500 page on a 1200×2600 pixel screen.
    private func page(_ mode: ScaleMode, _ start: StartPosition = .topRight, fixed: CGFloat = 1) -> ReaderPageGeometry {
        ReaderPageGeometry(imagePixels: CGSize(width: 1000, height: 1500), viewPixels: CGSize(width: 1200, height: 2600),
                           scaleMode: mode, startPosition: start, fixedScale: fixed)
    }

    @Test func scaleModesMatchAndroid() {
        #expect(page(.origin).scale == 1)
        #expect(page(.fitWidth).scale == 1.2)
        #expect(abs(page(.fitHeight).scale - 2600.0 / 1500) < 0.0001)
        #expect(page(.fit).scale == 1.2)
        #expect(page(.fixed, fixed: 3).scale == 3)
        #expect(page(.fixed, fixed: 40).scale == ReaderPageGeometry.maxScale)
    }

    @Test func aPageThatFitsIsCentredWhateverTheStartPosition() {
        let fit = page(.fit, .topLeft)
        #expect(fit.dst.midX == 600)
        #expect(fit.dst.midY == 1300)
    }

    @Test func startPositionPicksTheCornerOfAnOverflowingPage() {
        let zoomed = page(.fixed, .topRight, fixed: 3)
        #expect(zoomed.dst.maxX == 1200)
        #expect(zoomed.dst.minY == 0)
        let bottomLeft = page(.fixed, .bottomLeft, fixed: 3)
        #expect(bottomLeft.dst.minX == 0)
        #expect(bottomLeft.dst.maxY == 2600)
    }

    @Test func scrollingPastTheEdgeReturnsTheRemainderForPageTurns() {
        var zoomed = page(.fixed, .topLeft, fixed: 3)
        // 3000 px wide on a 1200 px screen: 1800 px to scroll, then the rest turns pages.
        let inside = zoomed.scroll(dx: 1000, dy: 0)
        #expect(inside.dx == 0)
        let past = zoomed.scroll(dx: 1000, dy: 0)
        #expect(past.dx == 200)
        #expect(zoomed.dst.maxX == 1200)
        var fitted = page(.fit)
        #expect(fitted.scroll(dx: 50, dy: 0).dx == 50, "A page that fits passes the whole drag on.")
    }

    @Test func doubleTapCyclesThroughTheSortedStops() {
        var geometry = page(.fit)
        // Stops: 1 (one image pixel per screen pixel), 1.2 (fit width), 1.733 (fit height), 3.467 (2× the larger).
        #expect(geometry.scaleStops.count == 4)
        #expect(abs(geometry.nextDoubleTapScale - 2600.0 / 1500) < 0.0001)
        geometry.scale(by: geometry.nextDoubleTapScale / geometry.scale, focus: CGPoint(x: 600, y: 1300))
        #expect(abs(geometry.nextDoubleTapScale - 2600.0 / 1500 * 2) < 0.0001)
        geometry.scale(by: geometry.nextDoubleTapScale / geometry.scale, focus: CGPoint(x: 600, y: 1300))
        #expect(geometry.nextDoubleTapScale == 1, "Past the last stop, the smallest comes next.")
    }

    @Test func pinchStaysWithinTenthAndTenTimes() {
        var geometry = page(.fit)
        geometry.scale(by: 100, focus: .zero)
        #expect(geometry.scale == ReaderPageGeometry.maxScale)
        geometry.scale(by: 0.0001, focus: .zero)
        #expect(geometry.scale == ReaderPageGeometry.minScale)
    }
}
