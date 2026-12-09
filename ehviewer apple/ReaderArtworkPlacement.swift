import CoreGraphics

/// Base layout shared by the native horizontal readers. All coordinates
/// start at the top left of the unzoomed, padded document.
struct ReaderArtworkPlacement: Equatable {
    let viewport: CGSize
    let scale: CGFloat
    let artworkFrame: CGRect
    let documentSize: CGSize
    let startOffset: CGPoint

    init?(artworkSize: CGSize, viewport: CGSize, mode: ScaleMode, start: StartPosition, fixedScale: CGFloat = 1) {
        guard [artworkSize.width, artworkSize.height, viewport.width, viewport.height]
            .allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let widthScale = viewport.width / artworkSize.width
        let heightScale = viewport.height / artworkSize.height
        let scale: CGFloat
        switch mode {
        case .origin: scale = 1
        case .fixed: scale = fixedScale.isFinite && fixedScale > 0 ? fixedScale : 1
        case .fitWidth: scale = widthScale
        case .fitHeight: scale = heightScale
        case .fit: scale = min(widthScale, heightScale)
        }
        let scaled = CGSize(width: artworkSize.width * scale, height: artworkSize.height * scale)
        guard scaled.width.isFinite, scaled.height.isFinite else { return nil }
        self.viewport = viewport
        self.scale = scale
        artworkFrame = CGRect(origin: Self.centeredOrigin(artwork: scaled, viewport: viewport), size: scaled)
        documentSize = CGSize(width: max(scaled.width, viewport.width), height: max(scaled.height, viewport.height))

        let end = CGPoint(x: documentSize.width - viewport.width, y: documentSize.height - viewport.height)
        switch start {
        case .topLeft: startOffset = .zero
        case .topRight: startOffset = CGPoint(x: end.x, y: 0)
        case .bottomLeft: startOffset = CGPoint(x: 0, y: end.y)
        case .bottomRight: startOffset = end
        case .center: startOffset = CGPoint(x: end.x / 2, y: end.y / 2)
        }
    }

    /// In fixed mode, refresh the base for incoming/neighbor pages without
    /// rebasing the camera of the page that just reported a manual scale.
    static func needsFixedRebase(mode: ScaleMode, wasActive: Bool, active: Bool,
                                 previousScale: CGFloat, scale: CGFloat) -> Bool {
        mode == .fixed && (active != wasActive || (!active && previousScale != scale))
    }

    static func centeredOrigin(artwork: CGSize, viewport: CGSize) -> CGPoint {
        CGPoint(x: max(0, (viewport.width - artwork.width) / 2),
                y: max(0, (viewport.height - artwork.height) / 2))
    }
}
