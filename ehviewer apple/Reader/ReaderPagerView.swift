//
//  ReaderPagerView.swift
//  ehviewer apple
//
//  Android GalleryView + PagerLayoutManager for 从左至右 and 从右至左
//  (docs/android-spec/reader.md C.5, D.1-D.4). Three pages are bound at a time. A drag
//  scrolls a zoomed or overflowing image first and the rest moves between pages; on release
//  the page turns only if the drag passed the page interval, and a fling never turns.
//

#if os(iOS)
import UIKit

/// GalleryView tap zones (reader.md D.1): thirds across; the centre column is split into
/// 菜单 (top half) and the seek panel (bottom half).
enum ReaderTapZone: Equatable {
    case left, right, menu, slider

    static func at(_ point: CGPoint, in size: CGSize) -> Self {
        let x = point.x / max(size.width, 1)
        let y = point.y / max(size.height, 1)
        if x < 1.0 / 3 { return .left }
        if x > 2.0 / 3 { return .right }
        return y < 0.5 ? .menu : .slider
    }
}

final class ReaderPagerView: UIView, UIGestureRecognizerDelegate {
    // MARK: Configuration

    private(set) var pageCount = 0
    private(set) var isRightToLeft = false
    /// Gap between pages in points: 48dp with 显示页面间隔, else 0 (reader.md C.4).
    private(set) var interval: CGFloat = 48
    private(set) var scaleMode: ScaleMode = .fit
    private(set) var startPosition: StartPosition = .topRight
    /// 固定缩放 uses the last pinch or double-tap scale for every new page.
    private(set) var fixedScale: CGFloat = 1

    // MARK: Callbacks

    /// The current page changed through a drag.
    var onPageChanged: ((Int) -> Void)?
    var onTap: ((ReaderTapZone) -> Void)?
    var onLongPress: ((Int) -> Void)?
    var onRetry: ((Int) -> Void)?
    var onFixedScaleChanged: ((CGFloat) -> Void)?

    // MARK: State

    private(set) var currentIndex = 0
    /// PagerLayoutManager.mOffset in points: positive shows part of the left page.
    private var offset: CGFloat = 0
    private var cells: [Int: ReaderPageCell] = [:]
    private var spareCells: [ReaderPageCell] = []
    private var contents: [Int: ReaderPageContent] = [:]

    private var firstScroll = true
    private var canScrollBetweenPages = false
    private var lastTranslation = CGPoint.zero
    private var isPinching = false
    private var lastPinchScale: CGFloat = 1
    private var scrolledInGesture = false
    private var touchStoppedAnimation = false
    private var animation: ReaderAnimation?
    /// PagerLayoutManager.mDeltaX / mDeltaY: how far a drag has pushed past an edge.
    private var edgeDelta = CGVector.zero
    private var touchLocation = CGPoint.zero
    private let edgeGlow = ReaderEdgeGlow()

    private var pixelsPerPoint: CGFloat { window?.screen.scale ?? traitCollection.displayScale }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "reader-pager"

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.delegate = self
        addGestureRecognizer(longPress)

        // One tap recognizer; ReaderTapDetector tells single from double taps the Android way.
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.require(toFail: longPress)
        addGestureRecognizer(tap)

        edgeGlow.frame = bounds
        edgeGlow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(edgeGlow)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Updates from the reader

    func configure(pageCount: Int, rightToLeft: Bool, interval: CGFloat,
                   scaleMode: ScaleMode, startPosition: StartPosition, fixedScale: CGFloat) {
        let layoutChanged = rightToLeft != isRightToLeft || interval != self.interval
        // A new 固定缩放 value comes from this pager's own pinch or double tap: pages placed
        // later use it, the page on screen keeps its zoom and position (PLM mScaleValue).
        let placementChanged = scaleMode != self.scaleMode || startPosition != self.startPosition
        let countChanged = pageCount != self.pageCount
        self.pageCount = pageCount
        isRightToLeft = rightToLeft
        self.interval = interval
        self.scaleMode = scaleMode
        self.startPosition = startPosition
        self.fixedScale = fixedScale
        if countChanged || layoutChanged {
            stopAnimation()
            offset = 0
            bindPages()
        }
        if placementChanged {
            // The dialog applies page scaling and start position to all bound pages.
            for cell in cells.values { cell.geometry = nil }
        }
        setNeedsLayout()
    }

    /// Jumps to a page with no slide (tap zones, keys, auto-turn and the seek bar, C.5).
    func show(page: Int) {
        guard page != currentIndex || cells[page] == nil else { return }
        stopAnimation()
        offset = 0
        currentIndex = page
        for cell in cells.values { recycle(cell) }
        cells.removeAll()
        bindPages()
        setNeedsLayout()
    }

    /// Content for the bound pages; anything else is ignored.
    func setContents(_ newContents: [Int: ReaderPageContent]) {
        contents = newContents
        for (index, cell) in cells {
            if let content = newContents[index], cell.update(content) {
                cell.setNeedsLayout()
            }
        }
        setNeedsLayout()
    }

    /// The left tap zone, a key or auto-turn: the page changes with no slide (C.5). With no
    /// page there, the edge glows instead (PLM onPageLeft / onPageRight).
    @discardableResult
    func turnLeft() -> Bool {
        guard leftIndex != nil else {
            if pageCount > 0 { edgeGlow.overScroll(.left) }
            return false
        }
        stopAnimation()
        offset = 0
        pageLeft()
        setNeedsLayout()
        return true
    }

    @discardableResult
    func turnRight() -> Bool {
        guard rightIndex != nil else {
            if pageCount > 0 { edgeGlow.overScroll(.right) }
            return false
        }
        stopAnimation()
        offset = 0
        pageRight()
        setNeedsLayout()
        return true
    }

    // MARK: Binding

    private var leftIndex: Int? {
        let index = isRightToLeft ? currentIndex + 1 : currentIndex - 1
        return (0..<pageCount).contains(index) ? index : nil
    }

    private var rightIndex: Int? {
        let index = isRightToLeft ? currentIndex - 1 : currentIndex + 1
        return (0..<pageCount).contains(index) ? index : nil
    }

    private var currentCell: ReaderPageCell? { cells[currentIndex] }

    private func bindPages() {
        guard pageCount > 0 else {
            for cell in cells.values { recycle(cell) }
            cells.removeAll()
            return
        }
        currentIndex = min(max(0, currentIndex), pageCount - 1)
        let wanted = Set([currentIndex, leftIndex, rightIndex].compactMap { $0 })
        for (index, cell) in cells where !wanted.contains(index) {
            recycle(cell)
            cells[index] = nil
        }
        for index in wanted where cells[index] == nil {
            let cell = spareCells.popLast() ?? ReaderPageCell()
            cell.bind(index: index)
            if let content = contents[index] { cell.update(content) }
            insertSubview(cell, belowSubview: edgeGlow)
            cells[index] = cell
        }
    }

    private func recycle(_ cell: ReaderPageCell) {
        cell.removeFromSuperview()
        cell.bind(index: -1)
        spareCells.append(cell)
    }

    private func pageLeft() {
        guard let index = leftIndex else { return }
        currentIndex = index
        bindPages()
        onPageChanged?(index)
    }

    private func pageRight() {
        guard let index = rightIndex else { return }
        currentIndex = index
        bindPages()
        onPageChanged?(index)
    }

    // MARK: Layout

    private var lastLayoutSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        EhDiagnostics.count("ReaderPager.layout")
        if bounds.size != lastLayoutSize {
            EhDiagnostics.log("reader pager size \(Int(bounds.width))x\(Int(bounds.height)) pages=\(pageCount)")
            // A new viewport places every page again (Android recreates on rotation).
            lastLayoutSize = bounds.size
            stopAnimation()
            offset = 0
            for cell in cells.values { cell.geometry = nil }
        }
        let width = bounds.width
        for (index, cell) in cells {
            let x: CGFloat
            if index == currentIndex { x = offset }
            else if index == leftIndex { x = offset - width - interval }
            else { x = offset + width + interval }
            cell.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            placeImage(in: cell)
        }
    }

    private func placeImage(in cell: ReaderPageCell) {
        guard let pixels = cell.imagePixels else { return }
        if cell.geometry == nil {
            let ppp = pixelsPerPoint
            let geometry = ReaderPageGeometry(
                imagePixels: pixels,
                viewPixels: CGSize(width: bounds.width * ppp, height: bounds.height * ppp),
                scaleMode: scaleMode, startPosition: startPosition, fixedScale: fixedScale)
            guard geometry.isValid else { return }
            cell.geometry = geometry
        }
        cell.applyGeometry(pixelsPerPoint: pixelsPerPoint)
    }

    // MARK: Touches

    /// PagerLayoutManager.onUp: every edge glow recedes when the last finger lifts.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if event?.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true {
            edgeGlow.releaseAll()
        }
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        edgeGlow.releaseAll()
        super.touchesCancelled(touches, with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // PagerLayoutManager.onDown: a touch stops every animation, and a tap that did so
        // is not a tap (PLM:426-431, 781-783).
        if event?.allTouches?.count == touches.count {
            scrolledInGesture = false
            touchStoppedAnimation = animation != nil
            edgeDelta = .zero
        }
        stopAnimation()
        super.touchesBegan(touches, with: event)
    }

    /// A drag from the leading edge is Back (Android's system gesture comes before the
    /// reader); the page drag waits for it to fail. Elsewhere Back never sees the touch.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPanGestureRecognizer && other is LeadingEdgeBackGesture
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer) ||
            (gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
    }

    // MARK: Drag (PagerLayoutManager.scrollInternal / onUp / onFling)

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            firstScroll = true
            lastTranslation = .zero
            fallthrough
        case .changed:
            guard !isPinching else { return }
            let translation = pan.translation(in: self)
            touchLocation = pan.location(in: self)
            let dx = -(translation.x - lastTranslation.x)
            let dy = -(translation.y - lastTranslation.y)
            lastTranslation = translation
            guard dx != 0 || dy != 0 else { return }
            scrolledInGesture = true
            scrollInternal(dx: dx, dy: dy)
        case .ended, .cancelled, .failed:
            edgeGlow.releaseAll()
            guard !isPinching else { return }
            let velocity = pan.velocity(in: self)
            if offset == 0 {
                fling(velocity: velocity)
            } else {
                settlePages()
            }
        default:
            break
        }
    }

    /// dx/dy use Android's sign: positive when the finger moves left/up.
    private func scrollInternal(dx: CGFloat, dy: CGFloat) {
        guard currentCell != nil else { return }
        if firstScroll {
            canScrollBetweenPages = abs(dx) > abs(dy) * 1.5
            firstScroll = false
        }
        var remainX = dx
        var remainY = dy
        var canImageScroll = true
        var guardCount = 0
        while (remainX != 0 || remainY != 0) && guardCount < 8 {
            guardCount += 1
            if offset == 0 && canImageScroll {
                let remain = scrollImage(dx: remainX, dy: remainY)
                remainX = remain.dx
                remainY = remain.dy
                canImageScroll = false
                edgeDelta = .zero
            } else if remainX == 0 ||
                        (leftIndex == nil && offset == 0 && remainX < 0) ||
                        (rightIndex == nil && offset == 0 && remainX > 0) {
                // On the edge.
                overScrollEdge(dx: remainX, dy: remainY)
                remainX = 0
                remainY = 0
            } else if canScrollBetweenPages {
                remainX = scrollBetweenPages(remainX)
                canImageScroll = true
                edgeDelta = .zero
            } else {
                remainX = 0
                remainY = 0
                edgeDelta = .zero
            }
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// PagerLayoutManager.overScrollEdge (596-628): the accumulated push pulls the glow at
    /// that edge, and releases the opposite one. Up and down only for a page taller than the screen.
    private func overScrollEdge(dx: CGFloat, dy: CGFloat) {
        edgeDelta.dx += dx
        edgeDelta.dy += dy
        if edgeDelta.dx < 0 {
            edgeGlow.pull(-edgeDelta.dx, position: touchLocation.y, edge: .left)
            if !edgeGlow.isFinished(.right) { edgeGlow.release(.right) }
        } else if edgeDelta.dx > 0 {
            edgeGlow.pull(edgeDelta.dx, position: touchLocation.y, edge: .right)
            if !edgeGlow.isFinished(.left) { edgeGlow.release(.left) }
        }
        guard let geometry = currentCell?.geometry, geometry.dst.height > geometry.viewPixels.height else { return }
        if edgeDelta.dy < 0 {
            edgeGlow.pull(-edgeDelta.dy, position: touchLocation.x, edge: .top)
            if !edgeGlow.isFinished(.bottom) { edgeGlow.release(.bottom) }
        } else if edgeDelta.dy > 0 {
            edgeGlow.pull(edgeDelta.dy, position: touchLocation.x, edge: .bottom)
            if !edgeGlow.isFinished(.top) { edgeGlow.release(.top) }
        }
    }

    /// Scrolls the current image; returns what it could not take, in points.
    private func scrollImage(dx: CGFloat, dy: CGFloat) -> CGVector {
        guard let cell = currentCell, var geometry = cell.geometry else { return CGVector(dx: dx, dy: dy) }
        let ppp = pixelsPerPoint
        let remain = geometry.scroll(dx: dx * ppp, dy: dy * ppp)
        cell.geometry = geometry
        cell.applyGeometry(pixelsPerPoint: ppp)
        return CGVector(dx: remain.dx / ppp, dy: remain.dy / ppp)
    }

    /// PagerLayoutManager.scrollBetweenPages (547-597).
    private func scrollBetweenPages(_ dx: CGFloat) -> CGFloat {
        let width = bounds.width
        if dx < 0 {
            let limit = leftIndex == nil ? 0 : width + interval
            if dx > offset - limit {
                offset -= dx
                return 0
            }
            let hasLeft = leftIndex != nil
            let remain = dx + limit - offset
            offset = 0
            if hasLeft { pageLeft() }
            return remain
        } else {
            let limit = rightIndex == nil ? 0 : -width - interval
            if dx < offset - limit {
                offset -= dx
                return 0
            }
            let hasRight = rightIndex != nil
            let remain = dx + limit - offset
            offset = 0
            if hasRight { pageRight() }
            return remain
        }
    }

    /// PagerLayoutManager.onUp (433-456): turn only past the page interval.
    private func settlePages() {
        guard offset != 0 else { return }
        let width = bounds.width
        let target: CGFloat
        if offset >= interval && leftIndex != nil {
            target = width + interval
        } else if offset <= -interval && rightIndex != nil {
            target = -width - interval
        } else {
            target = 0
        }
        let duration = (1 + 7 * abs(offset) / (width + interval)) * 0.1
        let start = offset
        animate(duration: duration, curve: { t in
            let u = t - 1
            return u * u * u * u * u + 1
        }, step: { [weak self] p in
            guard let self else { return }
            self.offset = start + (target - start) * p
            self.setNeedsLayout()
        }, completion: { [weak self] in
            guard let self else { return }
            self.offset = 0
            if target > 0 { self.pageLeft() } else if target < 0 { self.pageRight() }
            self.setNeedsLayout()
        })
    }

    /// A fling only scrolls inside a zoomed image (PLM:684-694).
    private func fling(velocity: CGPoint) {
        guard let cell = currentCell, let geometry = cell.geometry, geometry.overflows else { return }
        var v = CGVector(dx: -velocity.x, dy: -velocity.y)
        guard hypot(v.dx, v.dy) > 50 else { return }
        var last = CACurrentMediaTime()
        animate(duration: 3, curve: { $0 }, step: { [weak self] _ in
            guard let self else { return }
            let now = CACurrentMediaTime()
            let dt = now - last
            last = now
            let remain = self.scrollImage(dx: v.dx * dt, dy: v.dy * dt)
            // Fling.onFinish: a fling that ends on an edge with no page beyond it is absorbed.
            if remain.dx != 0 {
                if v.dx < 0, self.leftIndex == nil { self.edgeGlow.absorb(velocity: v.dx, edge: .left) }
                if v.dx > 0, self.rightIndex == nil { self.edgeGlow.absorb(velocity: v.dx, edge: .right) }
                v.dx = 0
            }
            if remain.dy != 0 {
                self.edgeGlow.absorb(velocity: v.dy, edge: v.dy < 0 ? .top : .bottom)
                v.dy = 0
            }
            // UIScrollView's normal deceleration, the platform's fling.
            let decay = pow(0.998, dt * 1000)
            v.dx *= decay
            v.dy *= decay
            if hypot(v.dx, v.dy) < 10 { self.stopAnimation() }
        }, completion: nil)
    }

    // MARK: Zoom

    private var canScale: Bool {
        offset == 0 && currentCell?.geometry != nil
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            // A pinch cannot start once a drag scrolled in the same gesture (GV:776-785).
            guard canScale, !scrolledInGesture else { return }
            isPinching = true
            lastPinchScale = 1
        case .changed:
            guard isPinching, pinch.numberOfTouches >= 2 else { return }
            let factor = pinch.scale / lastPinchScale
            lastPinchScale = pinch.scale
            scaleCurrent(by: factor, focus: pinch.location(in: self))
        default:
            if isPinching { isPinching = false }
        }
    }

    private func scaleCurrent(by factor: CGFloat, focus: CGPoint) {
        guard let cell = currentCell, var geometry = cell.geometry else { return }
        let ppp = pixelsPerPoint
        geometry.scale(by: factor, focus: CGPoint(x: focus.x * ppp, y: focus.y * ppp))
        cell.geometry = geometry
        cell.applyGeometry(pixelsPerPoint: ppp)
        fixedScale = geometry.scale
        onFixedScaleChanged?(geometry.scale)
    }

    private lazy var taps = ReaderTapDetector(
        onSingle: { [weak self] point in self?.singleTap(at: point) },
        onDouble: { [weak self] point in self?.doubleTap(at: point) })

    private func doubleTap(at focus: CGPoint) {
        guard !isPinching, let geometry = currentCell?.geometry else { return }
        let startScale = geometry.scale
        let endScale = geometry.nextDoubleTapScale
        var lastScale = startScale
        // SmoothScaler: 300 ms, FAST_SLOW (PLM:458-477, 1016-1050).
        animate(duration: 0.3, curve: { t in 1 - (1 - t) * (1 - t) }, step: { [weak self] p in
            guard let self else { return }
            let scale = startScale + (endScale - startScale) * p
            self.scaleCurrent(by: scale / lastScale, focus: focus)
            lastScale = scale
        }, completion: nil)
    }

    // MARK: Taps and long press

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard !touchStoppedAnimation else { return }
        taps.tap(at: tap.location(in: self))
    }

    private func singleTap(at point: CGPoint) {
        if let cell = cell(at: point), cell.errorTextContains(convert(point, to: cell)) {
            onRetry?(cell.index)
            return
        }
        onTap?(ReaderTapZone.at(point, in: bounds.size))
    }

    @objc private func handleLongPress(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, !touchStoppedAnimation, !isPinching,
              let cell = cell(at: press.location(in: self)) else { return }
        onLongPress?(cell.index)
    }

    private func cell(at point: CGPoint) -> ReaderPageCell? {
        cells.values.first { $0.frame.contains(point) }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UILongPressGestureRecognizer { return !isPinching }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // MARK: Animation

    private func animate(duration: CFTimeInterval, curve: @escaping (CGFloat) -> CGFloat,
                         step: @escaping (CGFloat) -> Void, completion: (() -> Void)?) {
        stopAnimation()
        animation = ReaderAnimation(duration: duration, curve: curve, step: step, completion: { [weak self] in
            self?.animation = nil
            completion?()
            self?.layoutIfNeeded()
        })
    }

    private func stopAnimation() {
        animation?.cancel()
        animation = nil
    }

    var isAnimating: Bool { animation != nil }
}

/// A display-link driven animation, like Android's GL `Animation`.
private final class ReaderAnimation {
    private var link: CADisplayLink?
    private let start = CACurrentMediaTime()
    private let duration: CFTimeInterval
    private let curve: (CGFloat) -> CGFloat
    private let step: (CGFloat) -> Void
    private let completion: () -> Void

    init(duration: CFTimeInterval, curve: @escaping (CGFloat) -> CGFloat,
         step: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        self.duration = max(0.001, duration)
        self.curve = curve
        self.step = step
        self.completion = completion
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        let t = min(1, CGFloat((CACurrentMediaTime() - start) / duration))
        step(curve(t))
        guard link != nil else { return }
        if t >= 1 {
            link?.invalidate()
            link = nil
            completion()
        }
    }

    func cancel() {
        link?.invalidate()
        link = nil
    }
}
#endif
