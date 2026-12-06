import CoreGraphics

/// Presentation of existing reader controls. Recognition stays in the reader views.
struct ReaderGestureGuidance {
    enum Input: Equatable { case touch, pointer }

    let direction: ReadingDirection

    var directionTitle: String {
        switch direction {
        case .leftToRight: "左→右"
        case .rightToLeft: "右→左"
        case .topToBottom: "上→下"
        }
    }

    var leftPageTitle: String { direction == .rightToLeft ? "下一页" : "上一页" }
    var rightPageTitle: String { direction == .rightToLeft ? "上一页" : "下一页" }
    func showsDoubleTapZoom(for input: Input) -> Bool {
        direction != .topToBottom || input == .touch
    }

    func motionTitle(for input: Input) -> String {
        if direction == .topToBottom { return "上下滚动阅读" }
        switch input {
        case .touch: return "左右滑动也可以翻页"
        case .pointer: return "使用滚轮或触控板翻页"
        }
    }
}

/// The canvas tap map is independent of zoom and navigation direction.
nonisolated enum ReaderArtworkTapMap {
    case androidTouch, desktop
    enum Target: Equatable { case settings, controls, left, right, none }

    var sideFraction: CGFloat { self == .androidTouch ? 1 / 3 : 0.30 }
    var settingsHeightFraction: CGFloat { 1.0 / 3.0 }
    var verticalDeadZone: CGFloat { self == .androidTouch ? 0 : 0.20 }

    func target(at point: CGPoint, in size: CGSize) -> Target {
        guard size.width > 0, size.height > 0 else { return .none }
        let x = point.x / size.width, y = point.y / size.height
        guard x >= 0, x < 1, y >= 0, y < 1 else { return .none }
        if self == .desktop, y <= verticalDeadZone || y >= 1 - verticalDeadZone { return .none }
        if x < sideFraction { return .left }
        if self == .androidTouch ? x >= 2.0 / 3.0 : x > 1 - sideFraction { return .right }
        if self == .androidTouch && y < settingsHeightFraction { return .settings }
        return .controls
    }
}
