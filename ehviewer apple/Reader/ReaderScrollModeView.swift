//
//  ReaderScrollModeView.swift
//  ehviewer apple
//
//  Android ScrollLayoutManager for 从上至下 (docs/android-spec/reader.md C.6, D.1-D.3).
//  Pages are fit to the width at the current zoom (1x-2x), separated by 28dp with
//  显示页面间隔. Unloaded pages are 256dp high. The current page is the first page any
//  part of which is on screen. Side taps move by about one screen. The strip does not
//  bounce: its ends glow, as GLEdgeView does (ReaderEdgeGlow).
//

#if os(iOS)
import UIKit

final class ReaderScrollModeView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    static let placeholderHeight: CGFloat = 256
    static let zoomRange: ClosedRange<CGFloat> = 1...2

    // MARK: Callbacks

    var onPageChanged: ((Int) -> Void)?
    var onTap: ((ReaderTapZone) -> Void)?
    var onLongPress: ((Int) -> Void)?
    var onRetry: ((Int) -> Void)?

    // MARK: State

    private let scrollView = UIScrollView()
    private(set) var pageCount = 0
    private(set) var interval: CGFloat = 28
    private(set) var zoom: CGFloat = 1
    private(set) var currentIndex = 0
    private var contents: [Int: ReaderPageContent] = [:]
    /// Height / width of every page whose image was seen, kept after the image is evicted
    /// so the strip does not jump when it comes back.
    private var aspects: [Int: CGFloat] = [:]
    private var tops: [CGFloat] = []
    private var cells: [Int: ReaderPageCell] = [:]
    private var spareCells: [ReaderPageCell] = []
    private var isLaying = false
    /// The page a jump asked for. Until the reader scrolls on its own, layout keeps this page's
    /// top at the screen top: before the strip has a size or its images, the jump is clamped by
    /// placeholder heights and the offset alone would land on an earlier page.
    private var requestedPage: Int?
    private var pinchStartZoom: CGFloat = 1
    private var touchStoppedFling = false
    private var zoomAnimation: CADisplayLink?
    private let edgeGlow = ReaderEdgeGlow()
    /// ScrollLayoutManager.mDeltaX / mDeltaY: how far a drag has pushed past an end.
    private var edgeDelta = CGVector.zero
    private var lastPanTranslation = CGPoint.zero
    /// The last scroll position and time, for the speed a fling hits an end with.
    private var lastScroll: (offset: CGPoint, time: CFTimeInterval)?
    private var flingVelocity = CGVector.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "reader-scroll"
        scrollView.delegate = self
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = false
        scrollView.decelerationRate = .normal
        addSubview(scrollView)
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleStripPan(_:)))
        edgeGlow.frame = bounds
        edgeGlow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(edgeGlow)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        scrollView.addGestureRecognizer(pinch)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.delegate = self
        scrollView.addGestureRecognizer(longPress)

        // One tap recognizer; ReaderTapDetector tells single from double taps the Android way.
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.require(toFail: longPress)
        tap.delegate = self
        scrollView.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Updates from the reader

    func configure(pageCount: Int, interval: CGFloat) {
        guard pageCount != self.pageCount || interval != self.interval else { return }
        let anchor = currentAnchor()
        self.pageCount = pageCount
        self.interval = interval
        relayout(keeping: anchor)
    }

    func setContents(_ newContents: [Int: ReaderPageContent]) {
        contents.merge(newContents) { _, new in new }
        var sizeChanged = false
        for (index, content) in newContents {
            if let image = content.image, image.size.width > 0 {
                let aspect = image.size.height / image.size.width
                if aspects[index] != aspect {
                    aspects[index] = aspect
                    sizeChanged = true
                }
            }
            cells[index]?.update(content)
        }
        // Keep only what is near the viewport; aspects stay.
        if contents.count > 64 {
            let keep = Set(newContents.keys)
            contents = contents.filter { keep.contains($0.key) }
        }
        if sizeChanged { relayout(keeping: currentAnchor()) } else { bindVisibleCells() }
    }

    /// Puts a page's top at the top of the screen (seek bar, jumps).
    func show(page: Int) {
        guard (0..<pageCount).contains(page), page < tops.count else { return }
        stopZoomAnimation()
        requestedPage = page
        isLaying = true
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: clampedY(tops[page])), animated: false)
        isLaying = false
        currentIndex = page
        bindVisibleCells()
    }

    var scrollOffsetY: CGFloat { scrollView.contentOffset.y }

    // MARK: Paging by tap, key and auto-turn (SLM:870-978)

    /// Scrolls up about one screen. Returns false at the very top.
    @discardableResult
    func pageUp() -> Bool {
        let y = scrollView.contentOffset.y
        guard y > 0.5 else {
            if pageCount > 0 { edgeGlow.overScroll(.top) }
            return false
        }
        let height = bounds.height
        let maxOffset = height - interval
        let visible = visiblePages()
        var delta = height / 2
        if let first = visible.first {
            let firstTop = tops[first] - y
            if firstTop >= 0 {
                if first > 0 {
                    delta = min(maxOffset, -(tops[first - 1] - y))
                }
            } else {
                delta = min(maxOffset, -firstTop)
            }
        }
        setY(y - delta)
        return true
    }

    /// Scrolls down about one screen. Returns false at the very bottom.
    @discardableResult
    func pageDown() -> Bool {
        let y = scrollView.contentOffset.y
        let height = bounds.height
        guard y < maxY - 0.5 else {
            if pageCount > 0 { edgeGlow.overScroll(.bottom) }
            return false
        }
        let maxOffset = height - interval
        let visible = visiblePages()
        var delta = height / 2
        if let last = visible.last {
            let lastBottom = tops[last] + pageHeight(last) - y
            if lastBottom <= height {
                if last + 1 < pageCount {
                    delta = min(maxOffset, tops[last + 1] + pageHeight(last + 1) - y - height)
                }
            } else {
                delta = min(maxOffset, lastBottom - height)
            }
        }
        setY(y + max(1, delta))
        return true
    }

    private func setY(_ y: CGFloat) {
        requestedPage = nil
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: clampedY(y)), animated: false)
    }

    // MARK: Layout

    private var pageWidth: CGFloat { bounds.width * zoom }

    private func pageHeight(_ index: Int) -> CGFloat {
        if let aspect = aspects[index] { return pageWidth * aspect }
        return Self.placeholderHeight
    }

    private var contentHeight: CGFloat {
        guard let last = tops.indices.last else { return 0 }
        return tops[last] + pageHeight(last)
    }

    private var maxY: CGFloat { max(0, contentHeight - bounds.height) }

    private func clampedY(_ y: CGFloat) -> CGFloat { min(maxY, max(0, y)) }

    private var lastSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        EhDiagnostics.count("ReaderStrip.layout")
        scrollView.frame = bounds
        if bounds.size != lastSize {
            EhDiagnostics.log("reader strip size \(Int(bounds.width))x\(Int(bounds.height))")
            let anchor = currentAnchor()
            lastSize = bounds.size
            relayout(keeping: anchor)
        }
    }

    private struct Anchor {
        let page: Int
        /// Fraction of the page above the screen top.
        let fraction: CGFloat
    }

    private func currentAnchor() -> Anchor? {
        guard !tops.isEmpty else { return nil }
        if let requestedPage, requestedPage < tops.count { return Anchor(page: requestedPage, fraction: 0) }
        let y = scrollView.contentOffset.y
        let page = firstVisiblePage(at: y)
        let height = max(1, pageHeight(page))
        return Anchor(page: page, fraction: (y - tops[page]) / height)
    }

    private func relayout(keeping anchor: Anchor?) {
        isLaying = true
        defer { isLaying = false }
        var y: CGFloat = 0
        tops = (0..<pageCount).map { index in
            defer { y += pageHeight(index) + interval }
            return y
        }
        scrollView.contentSize = CGSize(width: pageWidth, height: contentHeight)
        if let anchor, anchor.page < tops.count {
            let target = tops[anchor.page] + anchor.fraction * pageHeight(anchor.page)
            scrollView.contentOffset = CGPoint(x: min(max(0, pageWidth - bounds.width), max(0, scrollView.contentOffset.x)),
                                               y: clampedY(target))
        }
        for (index, cell) in cells { cell.frame = frame(of: index) }
        bindVisibleCells()
    }

    private func frame(of index: Int) -> CGRect {
        CGRect(x: 0, y: tops[index], width: pageWidth, height: pageHeight(index))
    }

    private func firstVisiblePage(at y: CGFloat) -> Int {
        // Binary search: the last page whose top is at or above y, unless its bottom is above y.
        var low = 0, high = tops.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tops[mid] <= y { low = mid } else { high = mid - 1 }
        }
        if low + 1 < tops.count, tops[low] + pageHeight(low) <= y { return low + 1 }
        return low
    }

    private func visiblePages() -> [Int] {
        guard !tops.isEmpty else { return [] }
        let y = scrollView.contentOffset.y
        let bottom = y + bounds.height
        var pages: [Int] = []
        var index = firstVisiblePage(at: y)
        while index < tops.count, tops[index] < bottom {
            pages.append(index)
            index += 1
        }
        return pages
    }

    private func bindVisibleCells() {
        let visible = visiblePages()
        guard let first = visible.first, let last = visible.last else {
            for cell in cells.values { recycle(cell) }
            cells.removeAll()
            return
        }
        let wanted = Set(max(0, first - 1)...min(pageCount - 1, last + 1))
        for (index, cell) in cells where !wanted.contains(index) {
            recycle(cell)
            cells[index] = nil
        }
        for index in wanted where cells[index] == nil {
            let cell = spareCells.popLast() ?? ReaderPageCell()
            cell.fillsBounds = true
            cell.bind(index: index)
            if let content = contents[index] { cell.update(content) }
            cell.frame = frame(of: index)
            scrollView.addSubview(cell)
            cells[index] = cell
        }
    }

    private func recycle(_ cell: ReaderPageCell) {
        cell.removeFromSuperview()
        cell.bind(index: -1)
        spareCells.append(cell)
    }

    private func updateCurrentPage(report: Bool) {
        guard !tops.isEmpty else { return }
        let page = firstVisiblePage(at: scrollView.contentOffset.y)
        guard page != currentIndex else { return }
        currentIndex = page
        if report { onPageChanged?(page) }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        requestedPage = nil
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        trackFling()
        guard !isLaying else { return }
        // A clamped jump still reports the page it asked for.
        if requestedPage != nil { bindVisibleCells(); return }
        bindVisibleCells()
        updateCurrentPage(report: true)
    }

    // MARK: Edges (SLM overScrollEdge 570-599, Fling.onFinish 1150-1163)

    @objc private func handleStripPan(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: self)
        switch pan.state {
        case .began:
            lastPanTranslation = translation
            edgeDelta = .zero
        case .changed:
            // Android's sign: positive when the finger moves left / up.
            let dx = -(translation.x - lastPanTranslation.x)
            let dy = -(translation.y - lastPanTranslation.y)
            lastPanTranslation = translation
            let offset = scrollView.contentOffset
            let maxX = max(0, scrollView.contentSize.width - bounds.width)
            let pushX: CGFloat = (offset.x <= 0.5 && dx < 0) || (offset.x >= maxX - 0.5 && dx > 0) ? dx : 0
            let pushY: CGFloat = (offset.y <= 0.5 && dy < 0) || (offset.y >= maxY - 0.5 && dy > 0) ? dy : 0
            if pushX == 0 && pushY == 0 {
                edgeDelta = .zero
            } else {
                overScrollEdge(dx: pushX, dy: pushY, at: pan.location(in: self))
            }
        default:
            edgeGlow.releaseAll()
        }
    }

    private func overScrollEdge(dx: CGFloat, dy: CGFloat, at location: CGPoint) {
        edgeDelta.dx += dx
        edgeDelta.dy += dy
        if edgeDelta.dx < 0 {
            edgeGlow.pull(-edgeDelta.dx, position: location.y, edge: .left)
            if !edgeGlow.isFinished(.right) { edgeGlow.release(.right) }
        } else if edgeDelta.dx > 0 {
            edgeGlow.pull(edgeDelta.dx, position: location.y, edge: .right)
            if !edgeGlow.isFinished(.left) { edgeGlow.release(.left) }
        }
        if edgeDelta.dy < 0 {
            edgeGlow.pull(-edgeDelta.dy, position: location.x, edge: .top)
            if !edgeGlow.isFinished(.bottom) { edgeGlow.release(.bottom) }
        } else if edgeDelta.dy > 0 {
            edgeGlow.pull(edgeDelta.dy, position: location.x, edge: .bottom)
            if !edgeGlow.isFinished(.top) { edgeGlow.release(.top) }
        }
    }

    /// A fling that stops at the top or bottom is absorbed by that end's glow.
    private func trackFling() {
        let now = CACurrentMediaTime()
        let offset = scrollView.contentOffset
        defer { lastScroll = (offset, now) }
        guard scrollView.isDecelerating, let last = lastScroll, now > last.time else {
            flingVelocity = .zero
            return
        }
        let dt = CGFloat(now - last.time)
        let velocity = CGVector(dx: (offset.x - last.offset.x) / dt, dy: (offset.y - last.offset.y) / dt)
        if velocity.dy != 0 { flingVelocity = velocity }
        if offset.y <= 0, flingVelocity.dy < 0 {
            edgeGlow.absorb(velocity: flingVelocity.dy, edge: .top)
            flingVelocity = .zero
        } else if offset.y >= maxY, maxY > 0, flingVelocity.dy > 0 {
            edgeGlow.absorb(velocity: flingVelocity.dy, edge: .bottom)
            flingVelocity = .zero
        }
    }

    // MARK: Zoom (SLM:549-563, 795-830)

    private func setZoom(_ newZoom: CGFloat, focus: CGPoint) {
        requestedPage = nil
        let clamped = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, newZoom))
        guard clamped != zoom, !tops.isEmpty else { return }
        let offset = scrollView.contentOffset
        let contentPoint = CGPoint(x: offset.x + focus.x, y: offset.y + focus.y)
        let page = firstVisiblePage(at: contentPoint.y)
        let fraction = (contentPoint.y - tops[page]) / max(1, pageHeight(page))
        let fx = contentPoint.x / max(1, pageWidth)
        zoom = clamped
        relayout(keeping: nil)
        let newY = tops[page] + fraction * pageHeight(page) - focus.y
        let newX = fx * pageWidth - focus.x
        isLaying = true
        scrollView.contentOffset = CGPoint(x: min(max(0, pageWidth - bounds.width), max(0, newX)), y: clampedY(newY))
        isLaying = false
        bindVisibleCells()
        updateCurrentPage(report: true)
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            stopZoomAnimation()
            pinchStartZoom = zoom
        case .changed:
            setZoom(pinchStartZoom * pinch.scale, focus: pinch.location(in: self))
        default:
            break
        }
    }

    private lazy var taps = ReaderTapDetector(
        onSingle: { [weak self] point in self?.singleTap(at: point) },
        onDouble: { [weak self] point in self?.doubleTap(at: point) })

    private func doubleTap(at focus: CGPoint) {
        let start = zoom
        let end: CGFloat = zoom < 1.5 ? 2 : 1
        let began = CACurrentMediaTime()
        stopZoomAnimation()
        let link = CADisplayLink(target: ReaderBlockTarget { [weak self] in
            guard let self else { return }
            let t = min(1, CGFloat((CACurrentMediaTime() - began) / 0.3))
            let p = 1 - (1 - t) * (1 - t)
            self.setZoom(start + (end - start) * p, focus: focus)
            if t >= 1 { self.stopZoomAnimation() }
        }, selector: #selector(ReaderBlockTarget.fire))
        link.add(to: .main, forMode: .common)
        zoomAnimation = link
    }

    private func stopZoomAnimation() {
        zoomAnimation?.invalidate()
        zoomAnimation = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer || gestureRecognizer is UILongPressGestureRecognizer {
            touchStoppedFling = scrollView.isDecelerating
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPinchGestureRecognizer && other == scrollView.panGestureRecognizer
    }

    // MARK: Taps

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        // A tap that stops a fling is not a tap (SLM isTapOrPressEnable).
        guard !touchStoppedFling else { return }
        taps.tap(at: tap.location(in: self))
    }

    private func singleTap(at point: CGPoint) {
        if let cell = cell(at: convert(point, to: scrollView)), cell.errorTextContains(convert(point, to: cell)) {
            onRetry?(cell.index)
            return
        }
        onTap?(ReaderTapZone.at(point, in: bounds.size))
    }

    @objc private func handleLongPress(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, !touchStoppedFling, let cell = cell(at: press.location(in: scrollView)) else { return }
        onLongPress?(cell.index)
    }

    private func cell(at contentPoint: CGPoint) -> ReaderPageCell? {
        cells.values.first { $0.frame.contains(contentPoint) }
    }
}

/// Lets a CADisplayLink call a closure.
final class ReaderBlockTarget: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}
#endif
