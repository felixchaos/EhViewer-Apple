//
//  ReaderEdgeGlow.swift
//  ehviewer apple
//
//  Android GLEdgeView / GLEdgeEffect (docs/android-spec/reader.md C.5, C.6): the glow at an
//  edge the reader cannot scroll past. A drag past the first or last page (or the end of a
//  zoomed image) pulls it, a fling into an edge absorbs into it, and a tap, key or auto-turn
//  at the first or last page plays the 300 ms OverScroller pull (w / 7, then release). The
//  glow is an oval in `colorEdgeEffect` (grey_500) at alpha 0x33; GLEdgeEffect computes an
//  alpha but draws the colour as it is, so only the oval's height changes.
//

#if os(iOS)
import UIKit

final class ReaderEdgeGlow: UIView {
    enum Edge: Int, CaseIterable {
        case top, left, bottom, right

        var isVertical: Bool { self == .top || self == .bottom }
    }

    private var effects = Edge.allCases.map { _ in ReaderEdgeEffect() }
    private let shapes = Edge.allCases.map { _ in CAShapeLayer() }
    private var link: CADisplayLink?
    private var overScroll: (edge: Edge, start: CFTimeInterval, range: CGFloat, position: CGFloat)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        let color = UIColor(red: 0x9E / 255, green: 0x9E / 255, blue: 0x9E / 255, alpha: 0x33 / 255)
        for shape in shapes {
            shape.fillColor = color.cgColor
            layer.addSublayer(shape)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var pixelsPerPoint: CGFloat { window?.screen.scale ?? traitCollection.displayScale }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        for edge in Edge.allCases {
            shapes[edge.rawValue].frame = bounds
            if edge.isVertical {
                effects[edge.rawValue].setSize(width: w, height: h)
            } else {
                effects[edge.rawValue].setSize(width: h, height: w)
            }
        }
        render()
    }

    // MARK: GLEdgeView

    /// The content was pulled `offset` points past `edge`, the finger at `position` along it.
    func pull(_ offset: CGFloat, position: CGFloat, edge: Edge) {
        let fullLength = edge.isVertical ? bounds.height : bounds.width
        let fullPosition = edge.isVertical ? bounds.width : bounds.height
        guard fullLength > 0, fullPosition > 0 else { return }
        effects[edge.rawValue].onPull(offset / fullLength, displacement: position / fullPosition,
                                      pixelsPerPoint: pixelsPerPoint)
        start()
    }

    func release(_ edge: Edge) {
        effects[edge.rawValue].onRelease()
        start()
    }

    func releaseAll() {
        for edge in Edge.allCases { effects[edge.rawValue].onRelease() }
        start()
    }

    func isFinished(_ edge: Edge) -> Bool { effects[edge.rawValue].isFinished }

    /// A fling reached `edge` at `velocity` points per second.
    func absorb(velocity: CGFloat, edge: Edge) {
        guard isFinished(edge) else { return }
        effects[edge.rawValue].onAbsorb(velocity: Int(abs(velocity) * pixelsPerPoint))
        start()
    }

    /// PagerLayoutManager / ScrollLayoutManager.OverScroller: a page turn that has no page.
    func overScroll(_ edge: Edge) {
        let range = (edge.isVertical ? bounds.height : bounds.width) / 7
        let position = (edge.isVertical ? bounds.width : bounds.height) / 2
        overScroll = (edge, CACurrentMediaTime(), range, position)
        start()
    }

    // MARK: Drawing

    private func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        tick()
    }

    @objc private func tick() {
        if let run = overScroll {
            // FloatAnimation: 300 ms, linear, 0 → range.
            let t = min(1, CGFloat((CACurrentMediaTime() - run.start) / 0.3))
            pull(run.range * t, position: run.position, edge: run.edge)
            if t >= 1 {
                overScroll = nil
                release(run.edge)
            }
        }
        let active = render()
        if !active && overScroll == nil {
            link?.invalidate()
            link = nil
        }
    }

    @discardableResult
    private func render() -> Bool {
        let w = bounds.width, h = bounds.height
        var active = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for edge in Edge.allCases {
            var effect = effects[edge.rawValue]
            let still = effect.update()
            active = active || still
            let transform: CGAffineTransform
            switch edge {
            case .top: transform = .identity
            case .bottom: transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
            // rotate 90 then flip: (x, y) → (y, x).
            case .left: transform = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
            // translate w then rotate 90: (x, y) → (w − y, x).
            case .right: transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
            }
            shapes[edge.rawValue].path = effect.path(transform: transform)
            effects[edge.rawValue] = effect
        }
        CATransaction.commit()
        return active
    }
}

/// GLEdgeEffect, drawing the TOP edge in its own coordinates (x along the edge, y inwards).
private struct ReaderEdgeEffect {
    private static let recedeTime: CGFloat = 0.6
    private static let pullTime: CGFloat = 0.167
    private static let pullDecayTime: CGFloat = 2
    private static let maxAlpha: CGFloat = 0.5
    private static let minVelocity = 100
    private static let maxVelocity = 10_000
    private static let angle = CGFloat.pi / 6
    private static let pullDistanceAlphaGlowFactor: CGFloat = 0.8
    private static let velocityGlowFactor: CGFloat = 6

    private enum State { case idle, pull, absorb, recede, pullDecay }

    private var state = State.idle
    private var glowAlpha: CGFloat = 0
    private var glowScaleY: CGFloat = 0
    private var glowAlphaStart: CGFloat = 0
    private var glowAlphaFinish: CGFloat = 0
    private var glowScaleYStart: CGFloat = 0
    private var glowScaleYFinish: CGFloat = 0
    private var startTime: CFTimeInterval = 0
    private var duration: CGFloat = 0
    private var pullDistance: CGFloat = 0
    private var width: CGFloat = 0
    private var boundsHeight: CGFloat = 0
    private var radius: CGFloat = 0
    private var baseGlowScale: CGFloat = 1
    private var displacement: CGFloat = 0.5
    private var targetDisplacement: CGFloat = 0.5

    var isFinished: Bool { state == .idle }

    mutating func setSize(width: CGFloat, height: CGFloat) {
        let r = width * 0.75 / sin(Self.angle)
        let y = cos(Self.angle) * r
        let h = r - y
        let or = height * 0.75 / sin(Self.angle)
        let oy = cos(Self.angle) * or
        let oh = or - oy
        radius = r
        baseGlowScale = h > 0 ? min(oh / h, 1) : 1
        self.width = width
        boundsHeight = min(height, h)
    }

    mutating func onPull(_ deltaDistance: CGFloat, displacement: CGFloat, pixelsPerPoint: CGFloat) {
        let now = CACurrentMediaTime()
        targetDisplacement = displacement
        if state == .pullDecay && CGFloat(now - startTime) < duration { return }
        if state != .pull { glowScaleY = max(0, glowScaleY) }
        state = .pull
        startTime = now
        duration = Self.pullTime
        pullDistance += deltaDistance
        glowAlpha = min(Self.maxAlpha, glowAlpha + abs(deltaDistance) * Self.pullDistanceAlphaGlowFactor)
        glowAlphaStart = glowAlpha
        if pullDistance == 0 {
            glowScaleY = 0
        } else {
            // In Android's pixels: the bounds' height is a pixel length there.
            let scale = max(0, 1 - 1 / sqrt(abs(pullDistance) * boundsHeight * pixelsPerPoint) - 0.3) / 0.7
            glowScaleY = scale
        }
        glowScaleYStart = glowScaleY
        glowAlphaFinish = glowAlpha
        glowScaleYFinish = glowScaleY
    }

    mutating func onRelease() {
        pullDistance = 0
        guard state == .pull || state == .pullDecay else { return }
        state = .recede
        glowAlphaStart = glowAlpha
        glowScaleYStart = glowScaleY
        glowAlphaFinish = 0
        glowScaleYFinish = 0
        startTime = CACurrentMediaTime()
        duration = Self.recedeTime
    }

    mutating func onAbsorb(velocity: Int) {
        state = .absorb
        let v = CGFloat(min(max(Self.minVelocity, abs(velocity)), Self.maxVelocity))
        startTime = CACurrentMediaTime()
        duration = (0.15 + v * 0.02) / 1000
        glowAlphaStart = 0.3
        glowScaleYStart = max(glowScaleY, 0)
        glowScaleYFinish = min(0.025 + (v * (v / 100).rounded(.down) * 0.00015) / 2, 1)
        glowAlphaFinish = max(glowAlphaStart, min(v * Self.velocityGlowFactor * 0.00001, Self.maxAlpha))
        targetDisplacement = 0.5
    }

    /// GLEdgeEffect.update; returns whether the effect still draws.
    mutating func update() -> Bool {
        guard state != .idle else { return false }
        let t = duration > 0 ? min(CGFloat(CACurrentMediaTime() - startTime) / duration, 1) : 1
        // DecelerateInterpolator.
        let interp = 1 - (1 - t) * (1 - t)
        glowAlpha = glowAlphaStart + (glowAlphaFinish - glowAlphaStart) * interp
        glowScaleY = glowScaleYStart + (glowScaleYFinish - glowScaleYStart) * interp
        displacement = (displacement + targetDisplacement) / 2
        if t >= 1 - 0.001 {
            switch state {
            case .absorb, .pull:
                state = state == .absorb ? .recede : .pullDecay
                startTime = CACurrentMediaTime()
                duration = state == .recede ? Self.recedeTime : Self.pullDecayTime
                glowAlphaStart = glowAlpha
                glowScaleYStart = glowScaleY
                glowAlphaFinish = 0
                glowScaleYFinish = 0
            case .pullDecay:
                state = .recede
            case .recede:
                state = .idle
            case .idle:
                break
            }
        }
        if state == .recede && glowScaleY == 0 { state = .idle }
        return true
    }

    /// GLEdgeEffect.draw: the oval centred `radius` above the glow's bottom, scaled in y about
    /// the edge and moved along it with the finger.
    func path(transform: CGAffineTransform) -> CGPath? {
        guard state != .idle, width > 0 else { return nil }
        let scaleY = min(glowScaleY, 1) * baseGlowScale
        guard scaleY > 0 else { return nil }
        let centerX = width / 2
        let centerY = boundsHeight - radius
        let shift = width * (max(0, min(displacement, 1)) - 0.5) / 2
        let oval = CGRect(x: centerX + shift - radius, y: (centerY - radius) * scaleY,
                          width: 2 * radius, height: 2 * radius * scaleY)
        var t = transform
        return CGPath(ellipseIn: oval, transform: &t)
    }
}
#endif
