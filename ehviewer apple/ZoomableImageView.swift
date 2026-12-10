//
//  ZoomableImageView.swift
//  ehviewer apple
//
//  可缩放图片视图 — 对齐 Android GalleryView 的缩放/平移逻辑
//  使用 UIScrollView (iOS) / NSScrollView (macOS) 实现原生级缩放体验
//

import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Layout only. The native zoom host renders these original decoded images
/// as separate layers rather than creating a third, flattened bitmap.
struct ReaderImageCanvas {
    struct Layer {
        let image: PlatformImage
        let unitRect: CGRect
        var page: Int? = nil

        func frame(in size: CGSize) -> CGRect {
            unitRect.applying(.init(scaleX: size.width, y: size.height))
        }
    }

    let size: CGSize
    let layers: [Layer]

    #if os(macOS)
    // Keeps the same native input surface available while a page loads.
    static let placeholder = Self(size: CGSize(width: 1, height: 1), layers: [])
    #endif

    static func single(_ image: PlatformImage) -> Self {
        .init(size: image.size, layers: [.init(image: image, unitRect: .init(x: 0, y: 0, width: 1, height: 1))])
    }

    static func pair(left: (PlatformImage, Int), right: (PlatformImage, Int)) -> Self {
        let width = left.0.size.width + right.0.size.width
        let height = max(left.0.size.height, right.0.size.height)
        guard width > 0, height > 0 else { return .single(left.0) }
        let toUnit = CGAffineTransform(scaleX: 1 / width, y: 1 / height)
        func layer(_ item: (PlatformImage, Int), x: CGFloat) -> Layer {
            let rect = CGRect(x: x, y: (height - item.0.size.height) / 2,
                              width: item.0.size.width, height: item.0.size.height)
            return .init(image: item.0, unitRect: rect.applying(toUnit), page: item.1)
        }
        return .init(size: .init(width: width, height: height),
                     layers: [layer(left, x: 0), layer(right, x: left.0.size.width)])
    }

    func hasSameArtwork(as other: Self) -> Bool {
        size == other.size && layers.count == other.layers.count &&
            zip(layers, other.layers).allSatisfy { actual, next in
                actual.image === next.image && actual.unitRect == next.unitRect
            }
    }
}

// MARK: - iOS 实现

#if os(iOS)
struct ZoomableImageView: UIViewRepresentable {
    let artwork: ReaderImageCanvas
    let scaleMode: ScaleMode
    let startPosition: StartPosition
    var fixedScale: CGFloat = 1
    var isActiveArtwork = true
    var beginUserZoom: ReaderArtworkZoomCapture.Begin?
    /// 单击回调 — 传入点击位置(相对于视口)和视口尺寸，由调用方判断触发区域
    /// 对齐 Android GalleryView: 单击和双击互斥，双击优先 (require(toFail:))
    var onSingleTap: ((CGPoint, CGSize) -> Void)?
    /// A stationary press in the image's normalized coordinates, after zoom.
    var onImageLongPress: ((CGPoint) -> Void)?
    /// 缩放状态变化回调 — 通知外层当前是否处于放大状态
    var onZoomChanged: ((Bool) -> Void)?
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    var fixturePage: Int? = nil
    #endif

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onZoomChanged: onZoomChanged)
    }

    func makeUIView(context: Context) -> ZoomableScrollView {
        let scrollView = ZoomableScrollView(frame: .zero)
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.bounces = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.panGestureRecognizer.isEnabled = false
        scrollView.scaleMode = scaleMode
        scrollView.startPosition = startPosition
        scrollView.fixedScale = fixedScale
        scrollView.isActiveArtwork = isActiveArtwork
        context.coordinator.beginUserZoom = beginUserZoom
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        scrollView.fixturePage = fixturePage
        #endif

        scrollView.installViewportTouchSurface()
        let imageView = ReaderZoomArtworkView(artwork: artwork)
        imageView.tag = 1001
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView

        // 双击缩放手势 (对齐 Android GalleryView 双击缩放)
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        // 单击手势 — 始终添加 (对齐 Android: 单击/双击互斥，由调用方根据位置判断区域动作)
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)  // 双击优先: 必须等双击失败后才触发单击
        scrollView.addGestureRecognizer(singleTap)

        let imagePress = UILongPressGestureRecognizer(target: context.coordinator,
                                                       action: #selector(Coordinator.handleImageLongPress(_:)))
        imagePress.isEnabled = onImageLongPress != nil
        singleTap.require(toFail: imagePress)
        doubleTap.require(toFail: imagePress)
        scrollView.addGestureRecognizer(imagePress)
        context.coordinator.imagePress = imagePress
        context.coordinator.onImageLongPress = onImageLongPress

        return scrollView
    }

    func updateUIView(_ scrollView: ZoomableScrollView, context: Context) {
        guard let imageView = context.coordinator.imageView else { return }

        let imageChanged = imageView.apply(artwork)
        let scaleModeChanged = scrollView.scaleMode != scaleMode
        let startPositionChanged = scrollView.startPosition != startPosition
        let activeChanged = scrollView.isActiveArtwork != isActiveArtwork
        // Publishing the recent scale must not reset the page still under
        // the user's fingers. Incoming or inactive pages adopt the new base.
        let fixedPlacementChanged = ReaderArtworkPlacement.needsFixedRebase(mode: scaleMode,
            wasActive: scrollView.isActiveArtwork, active: isActiveArtwork,
            previousScale: scrollView.fixedScale, scale: fixedScale)
        let needsPlacement = imageChanged || scaleModeChanged || startPositionChanged || fixedPlacementChanged
        context.coordinator.beginUserZoom = beginUserZoom
        if activeChanged || needsPlacement { context.coordinator.zoomCapture.cancel() }
        scrollView.fixedScale = fixedScale
        scrollView.isActiveArtwork = isActiveArtwork

        if needsPlacement {
            scrollView.scaleMode = scaleMode
            scrollView.startPosition = startPosition
            scrollView.zoomScale = scrollView.minimumZoomScale
            scrollView.needsStartPositionApply = true
            scrollView.lastLayoutBoundsSize = .zero
        }

        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onImageLongPress = onImageLongPress
        context.coordinator.imagePress?.isEnabled = onImageLongPress != nil
        context.coordinator.onZoomChanged = onZoomChanged

        // 仅在需要重新布局时才调用 setNeedsLayout，避免不必要的重绘
        if needsPlacement {
            scrollView.setNeedsLayout()
        }
    }

    // MARK: - Coordinator

    class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: ReaderZoomArtworkView?
        weak var scrollView: ZoomableScrollView?
        weak var imagePress: UILongPressGestureRecognizer?
        var onImageLongPress: ((CGPoint) -> Void)?
        var onSingleTap: ((CGPoint, CGSize) -> Void)?
        var onZoomChanged: ((Bool) -> Void)?
        var beginUserZoom: ReaderArtworkZoomCapture.Begin?
        var zoomCapture = ReaderArtworkZoomCapture()
        private var lastIsZoomed: Bool = false

        init(onSingleTap: ((CGPoint, CGSize) -> Void)?, onZoomChanged: ((Bool) -> Void)?) {
            self.onSingleTap = onSingleTap
            self.onZoomChanged = onZoomChanged
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let zoomView = scrollView as? ZoomableScrollView else { return }
            zoomView.clampHorizontalOffset()
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            zoomView.refreshFixtureProbe()
            #endif
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let zoomView = scrollView as? ZoomableScrollView else { return }
            zoomView.centerImageView()
            zoomView.clampHorizontalOffset()
            zoomView.updateScrollInteraction()
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            zoomView.refreshFixtureProbe()
            #endif
            publishZoomState(zoomView)
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            guard let state = scrollView.pinchGestureRecognizer?.state,
                  state == .began || state == .changed else { return }
            zoomCapture.begin(viewport: scrollView.bounds.size, magnification: scrollView.zoomScale,
                              source: beginUserZoom, isNativePinch: true)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard let zoomView = scrollView as? ZoomableScrollView else { return }
            zoomView.updateScrollInteraction()
            publishZoomState(zoomView)
            guard zoomView.window != nil else { zoomCapture.cancel(); return }
            let state = scrollView.pinchGestureRecognizer?.state
            let submit = zoomCapture.finish(viewport: zoomView.bounds.size, base: zoomView.artworkBaseScale,
                                            magnification: scale, nativePinchCancelled: state == .cancelled || state == .failed)
            submit?()
        }

        private func publishZoomState(_ scrollView: UIScrollView) {
            let zoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
            guard zoomed != lastIsZoomed else { return }
            lastIsZoomed = zoomed
            // Layout changes can reset native zoom inside updateUIView.
            // Notify SwiftUI after that update, with only the latest state.
            Task { @MainActor [weak self] in
                guard let self, lastIsZoomed == zoomed, self.scrollView?.window != nil else { return }
                onZoomChanged?(zoomed)
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            zoomCapture.begin(viewport: scrollView.bounds.size, magnification: scrollView.zoomScale, source: beginUserZoom)

            if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
                // 已放大 → 缩小回 1x (对齐 Android GalleryView: 双击回 fitScale)
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            } else {
                // 在点击位置放大到 2.5x (对齐 Android GalleryView 双击缩放目标)
                let pointInView = gesture.location(in: imageView)
                let targetScale: CGFloat = 2.5
                let zoomWidth = scrollView.bounds.width / targetScale
                let zoomHeight = scrollView.bounds.height / targetScale
                let zoomRect = CGRect(
                    x: pointInView.x - zoomWidth / 2,
                    y: pointInView.y - zoomHeight / 2,
                    width: zoomWidth,
                    height: zoomHeight
                )
                scrollView.zoom(to: zoomRect, animated: true)
            }
        }

        @objc func handleImageLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let imageView,
                  let scrollView, !scrollView.isDragging,
                  !scrollView.isZooming, !scrollView.isDecelerating else { return }
            let point = gesture.location(in: imageView)
            let bounds = imageView.bounds
            guard bounds.width > 0, bounds.height > 0, bounds.contains(point) else { return }
            onImageLongPress?(CGPoint(x: (point.x - bounds.minX) / bounds.width,
                                      y: (point.y - bounds.minY) / bounds.height))
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            // 传入点击位置(相对于 scrollView 视口)和视口尺寸
            // 对齐 Android GalleryView.onSingleTapConfirmed: 由外层根据坐标判断区域
            let location = gesture.location(in: scrollView)
            let viewport = scrollView.bounds
            onSingleTap?(CGPoint(x: location.x - viewport.minX, y: location.y - viewport.minY),
                         viewport.size)
        }

    }
}

final class ReaderZoomArtworkView: UIView {
    private(set) var artwork: ReaderImageCanvas

    init(artwork: ReaderImageCanvas) {
        self.artwork = artwork
        super.init(frame: .zero)
        installLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @discardableResult
    func apply(_ new: ReaderImageCanvas) -> Bool {
        guard !artwork.hasSameArtwork(as: new) else { return false }
        artwork = new
        installLayers()
        return true
    }

    private func installLayers() {
        subviews.forEach { $0.removeFromSuperview() }
        for layer in artwork.layers {
            let view = UIImageView(image: layer.image)
            view.contentMode = .scaleToFill
            if layer.image.images != nil { view.startAnimating() }
            addSubview(view)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for (view, layer) in zip(subviews, artwork.layers) {
            view.frame = layer.frame(in: bounds.size)
        }
    }
}

/// 自定义 UIScrollView — 实现完整的 ScaleMode 布局逻辑 (对齐 Android ImageView.setScaleOffset)
/// 在 fit/fitWidth 模式的 1x 缩放时不拦截水平手势，让父 ScrollView 正常翻页
class ZoomableScrollView: UIScrollView {
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    var fixturePage: Int? {
        didSet {
            guard let fixturePage else { return }
            fixtureProbe.accessibilityIdentifier = "reader-zoom-page-\(fixturePage + 1)"
            if fixtureProbe.superview == nil { addSubview(fixtureProbe) }
            refreshFixtureProbe()
        }
    }
    private let fixtureProbe: UILabel = {
        let label = UILabel(frame: .zero)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .white
        label.isUserInteractionEnabled = false
        return label
    }()
    func refreshFixtureProbe() {
        guard fixturePage != nil else { return }
        fixtureProbe.text = zoomScale > minimumZoomScale + 0.01 ? "Zoomed" : "Fit"
        fixtureProbe.accessibilityValue = "\(Int(zoomScale * 1000))|\(-Int(contentOffset.y))"
        fixtureProbe.frame = CGRect(origin: bounds.origin, size: CGSize(width: 70, height: 22))
        bringSubviewToFront(fixtureProbe)
    }
    #endif

    /// 用于检测 bounds 是否变化，避免冗余布局
    var lastLayoutBoundsSize: CGSize = .zero
    /// 缩放模式 (对齐 Android ImageView.SCALE_*)
    var scaleMode: ScaleMode = .fit
    /// 起始位置 (对齐 Android ImageView.START_POSITION_*)
    var startPosition: StartPosition = .center
    var fixedScale: CGFloat = 1
    var isActiveArtwork = true
    private(set) var artworkBaseScale: CGFloat = 1
    /// 是否需要在下次布局时应用起始位置
    var needsStartPositionApply = true

    // Leave the view enabled to receive taps and pinches. Reject only
    // a pan that has nothing to move, so the outer reader can still page.
    private var allowsPan: Bool {
        zoomScale > minimumZoomScale + 0.01
            || contentSize.width > bounds.width + 1
            || contentSize.height > bounds.height + 1
    }

    func updateScrollInteraction() {
        // The artwork has no pan at fit. Do not make the outer pager wait
        // for a nested recognizer that cannot move anything. Taps and pinch
        // remain enabled; once zoom or the selected base scale overflows,
        // this canvas owns the pan on the axes it can actually scroll.
        let canPan = allowsPan
        if panGestureRecognizer.isEnabled != canPan { panGestureRecognizer.isEnabled = canPan }
        bounces = zoomScale <= minimumZoomScale + 0.01
    }

    /// Give fitted margins the same UIKit content hit path as the artwork,
    /// without extending the zoomed image or owning another gesture.
    private let viewportTouchSurface = UIView()

    func installViewportTouchSurface() {
        viewportTouchSurface.isAccessibilityElement = false
        viewportTouchSurface.accessibilityElementsHidden = true
        insertSubview(viewportTouchSurface, at: 0)
    }

    /// 已关联的父级 pan 手势 (用于 require(toFail:) 去重)
    private weak var linkedParentPan: UIPanGestureRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            setupParentGestureRelationship()
        }
    }

    /// 设置与父 ScrollView 的手势优先级关系 (解决 SwiftUI ScrollView 嵌套 UIScrollView 翻页冲突)
    /// 父级 pan 通过 require(toFail:) 等待内层 pan 失败后再识别
    /// 内层 pan 通过 gestureRecognizerShouldBegin 控制: 不需要滚动时返回 false → 立即 .failed → 父级翻页
    private func setupParentGestureRelationship() {
        guard linkedParentPan == nil else { return }
        var view: UIView? = self.superview
        while let current = view {
            if let scrollView = current as? UIScrollView, scrollView !== self {
                scrollView.panGestureRecognizer.require(toFail: self.panGestureRecognizer)
                linkedParentPan = scrollView.panGestureRecognizer
                break
            }
            view = current.superview
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        defer {
            if viewportTouchSurface.frame != bounds { viewportTouchSurface.frame = bounds }
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        defer { refreshFixtureProbe() }
        #endif

        // 确保父级手势关系已建立 (didMoveToWindow 可能未覆盖所有场景)
        if linkedParentPan == nil {
            setupParentGestureRelationship()
        }

        // 每次布局都钳制水平偏移，阻止 UIScrollView bounce 导致的横向黑边
        clampHorizontalOffset()

        // 仅在 1x (未缩放) 且 bounds 发生变化时重新计算图片布局
        guard zoomScale <= minimumZoomScale + 0.01 else {
            centerImageView()
            updateScrollInteraction()  // 缩放状态下也确保 pan 手势状态正确
            return
        }
        guard bounds.size != lastLayoutBoundsSize else {
            updateScrollInteraction()  // bounds 未变仍要同步手势状态 (view 复用场景)
            return
        }
        lastLayoutBoundsSize = bounds.size

        guard let imageView = viewWithTag(1001) as? ReaderZoomArtworkView,
              let placement = ReaderArtworkPlacement(artworkSize: imageView.artwork.size, viewport: bounds.size,
                                                      mode: scaleMode, start: startPosition,
                                                      fixedScale: fixedScale) else { return }
        artworkBaseScale = placement.scale
        imageView.frame = placement.artworkFrame
        contentSize = placement.artworkFrame.size
        if needsStartPositionApply {
            contentOffset = placement.startOffset
            needsStartPositionApply = false
        }
        updateScrollInteraction()
    }

    func centerImageView() {
        guard let imageView = viewWithTag(1001) as? ReaderZoomArtworkView else { return }
        let size = imageView.frame.size
        imageView.frame.origin = ReaderArtworkPlacement.centeredOrigin(artwork: size, viewport: bounds.size)
    }

    /// 钳制水平偏移到有效范围，防止横向漂移/黑边 (对齐 Android: 图片不允许水平越界)
    func clampHorizontalOffset() {
        let contentW = contentSize.width
        let boundsW = bounds.width
        guard contentW > 0 && boundsW > 0 else { return }

        var targetX = contentOffset.x
        if contentW <= boundsW + 1 {
            // 内容宽度 ≤ 视口: 锁定居中
            targetX = max(0, (contentW - boundsW) / 2)
        } else {
            // 放大时: 钳制到 [0, maxOffset]
            let maxX = contentW - boundsW
            targetX = min(max(0, targetX), maxX)
        }
        if abs(contentOffset.x - targetX) > 0.1 {
            contentOffset.x = targetX
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let panGesture = gestureRecognizer as? UIPanGestureRecognizer {
            let velocity = panGesture.velocity(in: self)
            let isHorizontalPan = abs(velocity.x) > abs(velocity.y)

            // The reader's scoped edge recognizer arbitrates Back. This
            // zoom view only decides whether the artwork can actually pan.
            if !allowsPan { return false }

            // ③ 滚动启用 (放大 或 1x 内容溢出):
            // 水平方向处理: 无水平溢出 → 直接透传; 有水平溢出 → 边缘透传
            // 对齐 Android GalleryView: 放大/宽图到达边缘可以翻下一页
            if isHorizontalPan {
                let contentOverflowsH = contentSize.width > bounds.width + 1
                if !contentOverflowsH {
                    // fitWidth 高图: 纵向可滚动但横向无溢出 → 水平 pan 透传给父翻页
                    return false
                }
                // 横向有溢出 (放大 / origin 模式宽图): 到达边缘时透传
                let atLeftEdge = contentOffset.x <= 0
                let atRightEdge = contentOffset.x >= contentSize.width - bounds.width - 1
                let panningLeft = velocity.x > 0   // 手指向右划 = 想看上一页
                let panningRight = velocity.x < 0  // 手指向左划 = 想看下一页

                if (atLeftEdge && panningLeft) || (atRightEdge && panningRight) {
                    return false
                }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

#else

// MARK: - macOS 实现

struct ZoomableImageView: NSViewRepresentable {
    enum Selection: Equatable {
        case page(Int)
        case spread(Int)
    }

    let artwork: ReaderImageCanvas
    let scaleMode: ScaleMode
    let startPosition: StartPosition
    var fixedScale: CGFloat = 1
    var isActiveArtwork = true
    var beginUserZoom: ReaderArtworkZoomCapture.Begin?
    var onSingleTap: ((CGPoint, CGSize) -> Void)?
    var onZoomChanged: ((Bool) -> Void)?
    var selection: Selection?
    var onWheelPageTurn: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onZoomChanged: onZoomChanged)
    }

    func makeNSView(context: Context) -> ReaderArtworkScrollView {
        let scrollView = ReaderArtworkScrollView(frame: .zero)
        scrollView.onWheelPageTurn = onWheelPageTurn
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = isActiveArtwork
        scrollView.minMagnification = 1.0
        scrollView.maxMagnification = 5.0
        scrollView.backgroundColor = .black

        let document = ReaderArtworkDocumentView(artwork: artwork)
        scrollView.documentView = document
        context.coordinator.document = document
        context.coordinator.scrollView = scrollView
        context.coordinator.scaleMode = scaleMode
        context.coordinator.startPosition = startPosition
        context.coordinator.fixedScale = fixedScale
        context.coordinator.isActiveArtwork = isActiveArtwork
        context.coordinator.selection = selection
        context.coordinator.beginUserZoom = beginUserZoom

        // 单击手势
        let singleTap = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfClicksRequired = 1
        scrollView.addGestureRecognizer(singleTap)

        // 双击手势
        let doubleTap = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfClicksRequired = 2
        singleTap.delaysPrimaryMouseButtonEvents = true
        scrollView.addGestureRecognizer(doubleTap)

        // 监听窗口 resize → 重新布局图片
        scrollView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.frameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: scrollView
        )

        // Track user-controlled magnification independently of layout resets.
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.magnificationWillStart(_:)),
            name: NSScrollView.willStartLiveMagnifyNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.magnificationDidChange(_:)),
            name: NSScrollView.didEndLiveMagnifyNotification,
            object: scrollView
        )

        return scrollView
    }

    func updateNSView(_ scrollView: ReaderArtworkScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let document = coordinator.document else { return }
        let artworkChanged = document.artworkView.apply(artwork)
        let selectionChanged = coordinator.selection != selection
        scrollView.onWheelPageTurn = onWheelPageTurn
        if scrollView.allowsMagnification != isActiveArtwork {
            scrollView.allowsMagnification = isActiveArtwork
        }
        let settingsChanged = coordinator.scaleMode != scaleMode || coordinator.startPosition != startPosition
        let activeChanged = coordinator.isActiveArtwork != isActiveArtwork
        let fixedPlacementChanged = ReaderArtworkPlacement.needsFixedRebase(mode: scaleMode,
            wasActive: coordinator.isActiveArtwork, active: isActiveArtwork,
            previousScale: coordinator.fixedScale, scale: fixedScale)
        if activeChanged { coordinator.zoomCapture.cancel() }
        coordinator.scaleMode = scaleMode
        coordinator.startPosition = startPosition
        coordinator.fixedScale = fixedScale
        coordinator.isActiveArtwork = isActiveArtwork
        coordinator.selection = selection
        coordinator.beginUserZoom = beginUserZoom
        coordinator.onSingleTap = onSingleTap
        coordinator.onZoomChanged = onZoomChanged
        coordinator.layoutIfNeeded(force: artworkChanged || selectionChanged || settingsChanged || fixedPlacementChanged)
    }

    class Coordinator: NSObject {
        weak var document: ReaderArtworkDocumentView?
        weak var scrollView: NSScrollView?
        var onSingleTap: ((CGPoint, CGSize) -> Void)?
        var onZoomChanged: ((Bool) -> Void)?
        var scaleMode: ScaleMode = .fit
        var startPosition: StartPosition = .topLeft
        var fixedScale: CGFloat = 1
        var isActiveArtwork = true
        var selection: Selection?
        var beginUserZoom: ReaderArtworkZoomCapture.Begin?
        var zoomCapture = ReaderArtworkZoomCapture()
        private var artworkBaseScale: CGFloat = 1
        private var lastViewSize: CGSize = .zero

        init(onSingleTap: ((CGPoint, CGSize) -> Void)?, onZoomChanged: ((Bool) -> Void)?) {
            self.onSingleTap = onSingleTap
            self.onZoomChanged = onZoomChanged
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func frameDidChange(_ notification: Notification) {
            layoutIfNeeded()
        }

        func layoutIfNeeded(force: Bool = false) {
            guard let scrollView, let document else { return }
            let clip = scrollView.contentView
            // Use the visible viewport, excluding any non-overlay scrollers;
            // frame size is unaffected by the current native magnification.
            let viewport = clip.frame.size
            guard force || viewport != lastViewSize,
                  let placement = ReaderArtworkPlacement(artworkSize: document.artworkView.artwork.size,
                                                          viewport: viewport, mode: scaleMode,
                                                          start: startPosition, fixedScale: fixedScale) else { return }
            zoomCapture.cancel()
            artworkBaseScale = placement.scale
            lastViewSize = viewport
            let wasZoomed = scrollView.magnification > 1.1
            if scrollView.magnification != 1 { scrollView.magnification = 1 }
            document.setFrameSize(placement.documentSize)
            document.artworkView.frame = placement.artworkFrame
            let visible = CGRect(origin: placement.startOffset, size: placement.viewport)
            clip.scroll(to: clip.convert(visible, from: document).origin)
            scrollView.reflectScrolledClipView(clip)

            if wasZoomed {
                Task { @MainActor [weak self] in
                    guard let self, let current = self.scrollView, current.magnification <= 1.1 else { return }
                    onZoomChanged?(false)
                }
            }
        }

        @objc func magnificationWillStart(_ notification: Notification) {
            guard let scrollView else { return }
            zoomCapture.begin(viewport: scrollView.contentView.frame.size, magnification: scrollView.magnification,
                              source: beginUserZoom)
        }

        @objc func magnificationDidChange(_ notification: Notification) {
            guard let scrollView else { return }
            onZoomChanged?(scrollView.magnification > 1.1)
            finishUserZoom()
        }

        private func finishUserZoom(id: UUID? = nil) {
            guard let scrollView, scrollView.window != nil else { zoomCapture.cancel(); return }
            let submit = zoomCapture.finish(id: id, viewport: scrollView.contentView.frame.size,
                                            base: artworkBaseScale, magnification: scrollView.magnification)
            submit?()
        }

        @objc func handleDoubleTap(_ gesture: NSClickGestureRecognizer) {
            guard isActiveArtwork, let scrollView else { return }
            let ticket = zoomCapture.begin(viewport: scrollView.contentView.frame.size,
                                           magnification: scrollView.magnification, source: beginUserZoom)
            let wasZoomed = scrollView.magnification > 1.1
            let point = gesture.location(in: scrollView.documentView)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                if wasZoomed { scrollView.animator().magnification = 1 }
                else { scrollView.animator().setMagnification(2.5, centeredAt: point) }
            }, completionHandler: { [weak self] in
                guard let ticket else { return }
                self?.finishUserZoom(id: ticket)
            })
            onZoomChanged?(!wasZoomed)
        }

        @objc func handleSingleTap(_ gesture: NSClickGestureRecognizer) {
            guard let scrollView else { return }
            let location = gesture.location(in: scrollView)
            let size = scrollView.bounds.size
            // macOS 坐标原点在左下角，翻转 Y 轴以匹配 iOS (左上角原点)
            let flippedLocation = CGPoint(x: location.x, y: size.height - location.y)
            onSingleTap?(flippedLocation, size)
        }
    }
}

/// Keep the scrollable surface at least as large as the viewport. Centering
/// the artwork inside this surface does not change the native clip origin.
final class ReaderArtworkDocumentView: NSView {
    let artworkView: ReaderZoomArtworkView
    override var isFlipped: Bool { true }

    init(artwork: ReaderImageCanvas) {
        artworkView = ReaderZoomArtworkView(artwork: artwork)
        super.init(frame: .zero)
        addSubview(artworkView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class ReaderZoomArtworkView: NSView {
    private(set) var artwork: ReaderImageCanvas
    override var isFlipped: Bool { true }

    init(artwork: ReaderImageCanvas) {
        self.artwork = artwork
        super.init(frame: .zero)
        installLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @discardableResult
    func apply(_ new: ReaderImageCanvas) -> Bool {
        guard !artwork.hasSameArtwork(as: new) else { return false }
        artwork = new
        installLayers()
        return true
    }

    private func installLayers() {
        subviews.forEach { $0.removeFromSuperview() }
        for layer in artwork.layers {
            let view = NSImageView(image: layer.image)
            view.imageScaling = .scaleAxesIndependently
            view.animates = true
            addSubview(view)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        for (view, layer) in zip(subviews, artwork.layers) {
            view.frame = layer.frame(in: bounds.size)
        }
    }
}

#endif
