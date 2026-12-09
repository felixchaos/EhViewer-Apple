import CoreGraphics
import Testing
@testable import ehviewer_apple
#if os(macOS)
import AppKit
#endif

@Suite struct ReaderArtworkPlacementTests {
    @Test func coverScalingCentersOnlyTheAxisWithoutOverflow() throws {
        let strip = CGSize(width: 800, height: 400)
        let viewport = CGSize(width: 300, height: 500)

        let fit = try #require(ReaderArtworkPlacement(artworkSize: strip, viewport: viewport,
                                                       mode: .fit, start: .bottomRight))
        #expect(fit.artworkFrame == CGRect(x: 0, y: 175, width: 300, height: 150))
        #expect(fit.documentSize == viewport)
        #expect(fit.startOffset == .zero)

        let height = try #require(ReaderArtworkPlacement(artworkSize: strip, viewport: viewport,
                                                          mode: .fitHeight, start: .bottomRight))
        #expect(height.artworkFrame == CGRect(x: 0, y: 0, width: 1000, height: 500))
        #expect(height.startOffset == CGPoint(x: 700, y: 0))

        let width = try #require(ReaderArtworkPlacement(artworkSize: CGSize(width: 300, height: 750),
                                                         viewport: viewport, mode: .fitWidth, start: .bottomLeft))
        #expect(width.artworkFrame == CGRect(x: 0, y: 0, width: 300, height: 750))
        #expect(width.startOffset == CGPoint(x: 0, y: 250))
    }

    @Test func anchorsCoverAllCornersAndCenterInAnOversizedDocument() throws {
        let dimensions = CGSize(width: 900, height: 700)
        let viewport = CGSize(width: 320, height: 260)
        for (start, expected): (StartPosition, CGPoint) in [
            (.topLeft, .zero),
            (.topRight, CGPoint(x: 580, y: 0)),
            (.bottomLeft, CGPoint(x: 0, y: 440)),
            (.bottomRight, CGPoint(x: 580, y: 440)),
            (.center, CGPoint(x: 290, y: 220)),
        ] {
            let placement = try #require(ReaderArtworkPlacement(artworkSize: dimensions, viewport: viewport,
                                                                 mode: .origin, start: start))
            #expect(placement.artworkFrame.origin == .zero)
            #expect(placement.documentSize == dimensions)
            #expect(placement.startOffset == expected)
        }
    }

    @Test func rejectsMissingOrNonFiniteGeometryWithoutChangingDrawingState() {
        #expect(ReaderArtworkPlacement(artworkSize: .zero, viewport: CGSize(width: 300, height: 500),
                                       mode: .fit, start: .center) == nil)
        #expect(ReaderArtworkPlacement(artworkSize: CGSize(width: 500, height: 300),
                                       viewport: CGSize(width: CGFloat.infinity, height: 500),
                                       mode: .fit, start: .center) == nil)
    }

    #if os(macOS)
    @MainActor
    @Test func nativeClipAppliesLiveStartEdgesWithoutReplacingArtwork() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 260))
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 1
        scrollView.maxMagnification = 5
        let artwork = NSImage(size: NSSize(width: 900, height: 700))
        let document = ReaderArtworkDocumentView(artwork: .single(artwork))
        scrollView.documentView = document
        let coordinator = ZoomableImageView.Coordinator(onSingleTap: nil, onZoomChanged: nil)
        coordinator.document = document
        coordinator.scrollView = scrollView
        coordinator.scaleMode = .origin

        coordinator.startPosition = .bottomRight
        coordinator.layoutIfNeeded(force: true)
        #expect(scrollView.documentVisibleRect.maxX == 900)
        #expect(scrollView.documentVisibleRect.maxY == 700)

        coordinator.startPosition = .topLeft
        coordinator.layoutIfNeeded(force: true)
        #expect(scrollView.documentVisibleRect.origin == .zero)
        #expect(scrollView.documentView === document)
        #expect(document.artworkView.artwork.layers[0].image === artwork)

        coordinator.scaleMode = .fit
        coordinator.layoutIfNeeded(force: true)
        #expect(abs(document.artworkView.frame.midX - scrollView.documentVisibleRect.midX) < 1)
        #expect(abs(document.artworkView.frame.midY - scrollView.documentVisibleRect.midY) < 1)
    }
    #endif
}
