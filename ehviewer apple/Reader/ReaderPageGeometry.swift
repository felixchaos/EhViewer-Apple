//
//  ReaderPageGeometry.swift
//  ehviewer apple
//
//  Android glgallery.ImageView geometry for one page (docs/android-spec/reader.md C.2, C.3,
//  D.2, D.3). Everything is in screen pixels, as on Android, so scale 1 shows one image
//  pixel per screen pixel (原始尺寸) and the 0.1x-10x limits mean the same thing.
//

import CoreGraphics

/// How one loaded page is scaled and where it sits in the reader's viewport.
struct ReaderPageGeometry: Equatable {
    static let minScale: CGFloat = 0.1
    static let maxScale: CGFloat = 10

    /// The decoded image size in pixels.
    let imagePixels: CGSize
    /// The viewport size in screen pixels.
    let viewPixels: CGSize
    private(set) var scale: CGFloat = 1
    /// The image's destination rectangle in viewport pixels (ImageView.mDst).
    private(set) var dst: CGRect = .zero

    init(imagePixels: CGSize, viewPixels: CGSize, scaleMode: ScaleMode,
         startPosition: StartPosition, fixedScale: CGFloat) {
        self.imagePixels = imagePixels
        self.viewPixels = viewPixels
        place(scaleMode: scaleMode, startPosition: startPosition, fixedScale: fixedScale)
    }

    var isValid: Bool {
        imagePixels.width > 0 && imagePixels.height > 0 && viewPixels.width > 0 && viewPixels.height > 0
    }

    /// ImageView.setScaleOffset (ImageView.java:360-459).
    private mutating func place(scaleMode: ScaleMode, startPosition: StartPosition, fixedScale: CGFloat) {
        guard isValid else { return }
        let w = viewPixels.width, h = viewPixels.height
        switch scaleMode {
        case .origin: scale = 1
        case .fitWidth: scale = w / imagePixels.width
        case .fitHeight: scale = h / imagePixels.height
        case .fit: scale = min(w / imagePixels.width, h / imagePixels.height)
        case .fixed: scale = fixedScale
        }
        scale = Self.clamp(scale)
        let tw = imagePixels.width * scale, th = imagePixels.height * scale
        let origin: CGPoint
        switch startPosition {
        case .topLeft: origin = .init(x: 0, y: 0)
        case .topRight: origin = .init(x: w - tw, y: 0)
        case .bottomLeft: origin = .init(x: 0, y: h - th)
        case .bottomRight: origin = .init(x: w - tw, y: h - th)
        case .center: origin = .init(x: (w - tw) / 2, y: (h - th) / 2)
        }
        dst = CGRect(origin: origin, size: CGSize(width: tw, height: th))
        adjustPosition()
    }

    /// ImageView.adjustPosition (321-357): an overflowing axis may not leave a gap at
    /// either edge; an axis that fits is centred.
    private mutating func adjustPosition() {
        let w = viewPixels.width, h = viewPixels.height
        if dst.width > w {
            if dst.minX > 0 { dst.origin.x = 0 }
            else if w - dst.maxX > 0 { dst.origin.x = w - dst.width }
        } else {
            dst.origin.x = (w - dst.width) / 2
        }
        if dst.height > h {
            if dst.minY > 0 { dst.origin.y = 0 }
            else if h - dst.maxY > 0 { dst.origin.y = h - dst.height }
        } else {
            dst.origin.y = (h - dst.height) / 2
        }
    }

    /// ImageView.scroll (461-521). `dx`/`dy` follow Android's sign: positive moves the
    /// viewport right/down over the image (the finger moves left/up). Returns the part
    /// the image could not take, with the same sign.
    mutating func scroll(dx: CGFloat, dy: CGFloat) -> CGVector {
        var remain = CGVector(dx: dx, dy: dy)
        let w = viewPixels.width, h = viewPixels.height
        if dst.width > w {
            dst.origin.x -= dx
            if dst.minX > 0 {
                remain.dx = -dst.minX
                dst.origin.x = 0
            } else if w - dst.maxX > 0 {
                remain.dx = w - dst.maxX
                dst.origin.x = w - dst.width
            } else {
                remain.dx = 0
            }
        }
        if dst.height > h {
            dst.origin.y -= dy
            if dst.minY > 0 {
                remain.dy = -dst.minY
                dst.origin.y = 0
            } else if h - dst.maxY > 0 {
                remain.dy = h - dst.maxY
                dst.origin.y = h - dst.height
            } else {
                remain.dy = 0
            }
        }
        return remain
    }

    /// ImageView.scale (523-550): multiply around a focus point in viewport pixels.
    mutating func scale(by factor: CGFloat, focus: CGPoint) {
        guard isValid, factor.isFinite, factor > 0 else { return }
        if (scale == Self.maxScale && factor >= 1) || (scale == Self.minScale && factor < 1) { return }
        let newScale = Self.clamp(scale * factor)
        let applied = newScale / scale
        scale = newScale
        let left = focus.x - (focus.x - dst.minX) * applied
        let top = focus.y - (focus.y - dst.minY) * applied
        dst = CGRect(x: left, y: top, width: imagePixels.width * newScale, height: imagePixels.height * newScale)
        adjustPosition()
    }

    /// ImageView.getScaleDefault (171-186): the double-tap stops, ascending.
    var scaleStops: [CGFloat] {
        guard isValid else { return [1] }
        let fitWidth = viewPixels.width / imagePixels.width
        let fitHeight = viewPixels.height / imagePixels.height
        return [1, fitWidth, fitHeight, max(fitWidth, fitHeight) * 2].map(Self.clamp).sorted()
    }

    /// PagerLayoutManager.onDoubleTapConfirmed (458-477): the first stop above the
    /// current scale, else the smallest.
    var nextDoubleTapScale: CGFloat {
        let stops = scaleStops
        return stops.first { scale < $0 - 0.01 } ?? stops[0]
    }

    /// ImageView.canFling (262-271).
    var overflows: Bool {
        dst.minX < 0 || dst.minY < 0 || dst.maxX > viewPixels.width || dst.maxY > viewPixels.height
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 1 }
        return min(maxScale, max(minScale, value))
    }
}
