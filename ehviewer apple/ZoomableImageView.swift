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
    let image: UIImage
    let scaleMode: ScaleMode
    let startPosition: StartPosition
    /// 是否允许在 1x 缩放时拦截水平滑动 (翻页模式需要 false 以允许 TabView 翻页)
    var allowsHorizontalScrollAtMinZoom: Bool = false
    /// 单击回调 — 传入点击位置(相对于视口)和视口尺寸，由调用方判断触发区域
    /// 对齐 Android GalleryView: 单击和双击互斥，双击优先 (require(toFail:))
    var onSingleTap: ((CGPoint, CGSize) -> Void)?
    /// A stationary press in the image's normalized coordinates, after zoom.
    var onImageLongPress: ((CGPoint) -> Void)?
    /// 缩放状态变化回调 — 通知外层当前是否处于放大状态
    var onZoomChanged: ((Bool) -> Void)?
    var canvas: ReaderImageCanvas?
    private var artwork: ReaderImageCanvas { canvas ?? .single(image) }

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
        scrollView.scaleMode = scaleMode
        scrollView.startPosition = startPosition
        scrollView.allowsHorizontalScrollAtMinZoom = allowsHorizontalScrollAtMinZoom

        let imageView = ReaderZoomArtworkView(artwork: artwork)
        imageView.tag = 1001
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView
        context.coordinator.allowsHorizontalScrollAtMinZoom = allowsHorizontalScrollAtMinZoom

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

        if imageChanged {
            scrollView.zoomScale = scrollView.minimumZoomScale
            scrollView.needsStartPositionApply = true
        }

        if scaleModeChanged {
            scrollView.scaleMode = scaleMode
            scrollView.needsStartPositionApply = true
        }

        if startPositionChanged {
            scrollView.startPosition = startPosition
            scrollView.needsStartPositionApply = true
        }

        if imageChanged || scaleModeChanged || startPositionChanged {
            scrollView.lastLayoutBoundsSize = .zero
        }

        context.coordinator.allowsHorizontalScrollAtMinZoom = allowsHorizontalScrollAtMinZoom
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onImageLongPress = onImageLongPress
        context.coordinator.imagePress?.isEnabled = onImageLongPress != nil
        context.coordinator.onZoomChanged = onZoomChanged

        // 同步 allowsHorizontalScrollAtMinZoom 到 ZoomableScrollView
        scrollView.allowsHorizontalScrollAtMinZoom = allowsHorizontalScrollAtMinZoom

        // 仅在需要重新布局时才调用 setNeedsLayout，避免不必要的重绘
        if imageChanged || scaleModeChanged || startPositionChanged {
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
        var allowsHorizontalScrollAtMinZoom: Bool = false
        private var lastIsZoomed: Bool = false

        init(onSingleTap: ((CGPoint, CGSize) -> Void)?, onZoomChanged: ((Bool) -> Void)?) {
            self.onSingleTap = onSingleTap
            self.onZoomChanged = onZoomChanged
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            // 始终钳制水平偏移，防止任何横向漂移/黑边 (对齐 Android GalleryView: 不允许水平越界)
            let contentW = scrollView.contentSize.width
            let boundsW = scrollView.bounds.width
            guard contentW > 0 && boundsW > 0 else { return }

            var targetX = scrollView.contentOffset.x
            if contentW <= boundsW + 1 {
                // 内容宽度 ≤ 视口: 锁定到居中位置，完全禁止水平移动
                targetX = max(0, (contentW - boundsW) / 2)
            } else {
                // 内容宽度 > 视口 (放大时): 钳制到有效范围 [0, maxOffset]，防止过度滚动
                let maxX = contentW - boundsW
                targetX = min(max(0, targetX), maxX)
            }
            if abs(scrollView.contentOffset.x - targetX) > 0.1 {
                scrollView.contentOffset.x = targetX
            }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let imageView else { return }
            // 居中图片 (对齐 Android GalleryView.layout)
            let boundsSize = scrollView.bounds.size
            var frameToCenter = imageView.frame

            if frameToCenter.size.width < boundsSize.width {
                frameToCenter.origin.x = (boundsSize.width - frameToCenter.size.width) / 2
            } else {
                frameToCenter.origin.x = 0
            }

            if frameToCenter.size.height < boundsSize.height {
                frameToCenter.origin.y = (boundsSize.height - frameToCenter.size.height) / 2
            } else {
                frameToCenter.origin.y = 0
            }

            imageView.frame = frameToCenter

            if let zoomScrollView = scrollView as? ZoomableScrollView {
                zoomScrollView.clampHorizontalOffset()
                zoomScrollView.updateScrollInteraction()

                let isZoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
                // 通知外层缩放状态变化
                if isZoomed != lastIsZoomed {
                    lastIsZoomed = isZoomed
                    onZoomChanged?(isZoomed)
                }
            }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if let zoomScrollView = scrollView as? ZoomableScrollView {
                zoomScrollView.updateScrollInteraction()

                let isZoomed = scale > scrollView.minimumZoomScale + 0.01
                if isZoomed != lastIsZoomed {
                    lastIsZoomed = isZoomed
                    onZoomChanged?(isZoomed)
                }
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }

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
    /// 用于检测 bounds 是否变化，避免冗余布局
    var lastLayoutBoundsSize: CGSize = .zero
    /// 缩放模式 (对齐 Android ImageView.SCALE_*)
    var scaleMode: ScaleMode = .fit
    /// 起始位置 (对齐 Android ImageView.START_POSITION_*)
    var startPosition: StartPosition = .center
    /// 是否需要在下次布局时应用起始位置
    var needsStartPositionApply = true
    /// 是否允许 1x 缩放时水平滚动 (垂直滚动模式需要)
    var allowsHorizontalScrollAtMinZoom: Bool = false

    // Leave the view enabled to receive taps and pinches. Reject only
    // a pan that has nothing to move, so the outer reader can still page.
    private var allowsPan: Bool {
        zoomScale > minimumZoomScale + 0.01
            || contentSize.width > bounds.width + 1
            || contentSize.height > bounds.height + 1
            || allowsHorizontalScrollAtMinZoom
    }

    func updateScrollInteraction() {
        bounces = zoomScale <= minimumZoomScale + 0.01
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

        guard let imageView = viewWithTag(1001) as? ReaderZoomArtworkView else { return }
        let imgSize = imageView.artwork.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }

        let wScale = bounds.width / imgSize.width
        let hScale = bounds.height / imgSize.height

        // 对齐 Android ImageView.setScaleOffset: 根据 scaleMode 计算缩放比例
        var fitScale: CGFloat
        switch scaleMode {
        case .origin:
            fitScale = 1.0
        case .fitWidth:
            fitScale = wScale
        case .fitHeight:
            fitScale = hScale
        case .fit:
            fitScale = min(wScale, hScale)
        case .fixed:
            fitScale = 1.0
        }

        let scaledW = imgSize.width * fitScale
        let scaledH = imgSize.height * fitScale

        // 设置 imageView 尺寸
        imageView.frame = CGRect(x: 0, y: 0, width: scaledW, height: scaledH)
        contentSize = CGSize(width: scaledW, height: scaledH)

        // 居中或边缘对齐 (对齐 Android ImageView.adjustPosition)
        centerImageView()

        // 应用起始位置 (对齐 Android ImageView startPosition)
        if needsStartPositionApply {
            applyStartPosition(scaledW: scaledW, scaledH: scaledH)
            needsStartPositionApply = false
        }

        // 布局完成后更新滚动状态 — 确保 1x 缩放时不拦截父 ScrollView 的翻页手势
        updateScrollInteraction()
    }

    /// 居中图片: 小于屏幕时居中，大于屏幕时对齐边缘 (对齐 Android ImageView.adjustPosition)
    private func centerImageView() {
        guard let imageView = viewWithTag(1001) as? ReaderZoomArtworkView else { return }
        var f = imageView.frame
        f.origin.x = f.width < bounds.width ? (bounds.width - f.width) / 2 : 0
        f.origin.y = f.height < bounds.height ? (bounds.height - f.height) / 2 : 0
        imageView.frame = f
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

    /// 设置初始滚动偏移 (对齐 Android ImageView startPosition 逻辑)
    private func applyStartPosition(scaledW: CGFloat, scaledH: CGFloat) {
        let maxOffsetX = max(0, scaledW - bounds.width)
        let maxOffsetY = max(0, scaledH - bounds.height)

        var offset: CGPoint
        switch startPosition {
        case .topLeft:
            offset = CGPoint(x: 0, y: 0)
        case .topRight:
            offset = CGPoint(x: maxOffsetX, y: 0)
        case .bottomLeft:
            offset = CGPoint(x: 0, y: maxOffsetY)
        case .bottomRight:
            offset = CGPoint(x: maxOffsetX, y: maxOffsetY)
        case .center:
            offset = CGPoint(x: maxOffsetX / 2, y: maxOffsetY / 2)
        }
        contentOffset = offset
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
    let image: NSImage
    let scaleMode: ScaleMode
    let startPosition: StartPosition
    var allowsHorizontalScrollAtMinZoom: Bool = false
    var onSingleTap: ((CGPoint, CGSize) -> Void)?
    var onZoomChanged: ((Bool) -> Void)?
    var canvas: ReaderImageCanvas?
    private var artwork: ReaderImageCanvas { canvas ?? .single(image) }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onZoomChanged: onZoomChanged)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView(frame: .zero)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 1.0
        scrollView.maxMagnification = 5.0
        scrollView.backgroundColor = .black

        let imageView = ReaderZoomArtworkView(artwork: artwork)
        scrollView.documentView = imageView
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView
        context.coordinator.scaleMode = scaleMode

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

        // 监听缩放变化 → 同步 isZoomed 状态
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.magnificationDidChange(_:)),
            name: NSScrollView.didEndLiveMagnifyNotification,
            object: scrollView
        )

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let imageView = context.coordinator.imageView else { return }
        let changed = imageView.apply(artwork)
        let needsLayout = changed || context.coordinator.scaleMode != scaleMode || context.coordinator.lastViewSize == .zero
        if changed { scrollView.magnification = 1.0 }
        context.coordinator.scaleMode = scaleMode
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onZoomChanged = onZoomChanged
        if needsLayout {
            Self.layoutImageStatic(in: scrollView, imageView: imageView, scaleMode: scaleMode)
            context.coordinator.lastViewSize = scrollView.bounds.size
        }
    }

    /// 对齐 Android ImageView.setScaleOffset 的缩放布局
    static func layoutImageStatic(in scrollView: NSScrollView, imageView: ReaderZoomArtworkView, scaleMode: ScaleMode) {
        let imgSize = imageView.artwork.size
        let viewSize = scrollView.bounds.size
        guard imgSize.width > 0, imgSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return }

        let wScale = viewSize.width / imgSize.width
        let hScale = viewSize.height / imgSize.height

        var fitScale: CGFloat
        switch scaleMode {
        case .origin:    fitScale = 1.0
        case .fitWidth:  fitScale = wScale
        case .fitHeight: fitScale = hScale
        case .fit:       fitScale = min(wScale, hScale)
        case .fixed:     fitScale = 1.0
        }

        let scaledW = imgSize.width * fitScale
        let scaledH = imgSize.height * fitScale

        // 居中 (对齐 Android adjustPosition: 小于视口时居中)
        let x = max(0, (viewSize.width - scaledW) / 2)
        let y = max(0, (viewSize.height - scaledH) / 2)
        imageView.frame = CGRect(x: x, y: y, width: scaledW, height: scaledH)
    }

    class Coordinator: NSObject {
        weak var imageView: ReaderZoomArtworkView?
        weak var scrollView: NSScrollView?
        var onSingleTap: ((CGPoint, CGSize) -> Void)?
        var onZoomChanged: ((Bool) -> Void)?
        var scaleMode: ScaleMode = .fit
        var lastViewSize: CGSize = .zero

        init(onSingleTap: ((CGPoint, CGSize) -> Void)?, onZoomChanged: ((Bool) -> Void)?) {
            self.onSingleTap = onSingleTap
            self.onZoomChanged = onZoomChanged
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        /// 窗口尺寸变化时重新布局图片
        @objc func frameDidChange(_ notification: Notification) {
            guard let scrollView, let imageView else { return }
            let newSize = scrollView.bounds.size
            guard newSize != lastViewSize, newSize.width > 0, newSize.height > 0 else { return }
            lastViewSize = newSize
            // 重新布局 (reset magnification 以适应新窗口尺寸)
            scrollView.magnification = 1.0
            ZoomableImageView.layoutImageStatic(in: scrollView, imageView: imageView, scaleMode: scaleMode)
            onZoomChanged?(false)
        }

        /// 缩放结束时同步 isZoomed 状态
        @objc func magnificationDidChange(_ notification: Notification) {
            guard let scrollView else { return }
            onZoomChanged?(scrollView.magnification > 1.1)
        }

        @objc func handleDoubleTap(_ gesture: NSClickGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.magnification > 1.1 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.3
                    scrollView.animator().magnification = 1.0
                }
                onZoomChanged?(false)
            } else {
                let point = gesture.location(in: scrollView.documentView)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.3
                    scrollView.animator().setMagnification(2.5, centeredAt: point)
                }
                onZoomChanged?(true)
            }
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
