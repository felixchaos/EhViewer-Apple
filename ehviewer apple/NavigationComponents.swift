//
//  NavigationComponents.swift
//  ehviewer apple
//
//  全局导航规范组件:
//  1. AppBackButton — 统一返回按钮 (Chevron 圆形半透明)
//  2. EdgeSwipeBackModifier — 恢复边缘滑动返回手势
//  3. NavigationBarCompact — 强制 inline 标题栏修饰符
//

import SwiftUI

#if os(iOS)
import UIKit
#endif

// MARK: - 1. 统一返回按钮 (对齐 Android Toolbar NavigationIcon)

/// 全局统一返回按钮 — 所有二级及深层页面使用同一样式
///
/// 样式: Chevron 图标 + 半透明圆形背景
/// 位置: 左上角叠加 (overlay alignment: .topLeading)
///
/// 使用方式:
/// ```swift
/// .overlay(alignment: .topLeading) {
///     AppBackButton { dismiss() }
/// }
/// ```
struct AppBackButton: View {
    static let hitTargetSize: CGFloat = 44

    let action: () -> Void
    
    /// 背景风格: 当页面有深色/图片背景时使用 dark, 普通页面用 light
    var style: Style = .dark
    var symbol = "chevron.left"
    var label = "返回"

    enum Style {
        case dark   // 白色图标 + 黑色半透明背景 (用于图片/深色背景上)
        case light  // 系统颜色 + 浅色材质背景 (用于普通列表页)
    }
    
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(style == .dark ? .white : Color.primary)
                .frame(width: 34, height: 34)
                .background(
                    style == .dark
                        ? AnyShapeStyle(.black.opacity(0.5))
                        : AnyShapeStyle(.ultraThinMaterial)
                )
                .clipShape(Circle())
                .frame(width: Self.hitTargetSize, height: Self.hitTargetSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 2. Native navigation-stack Back

#if os(iOS)
/// Keep UIKit's interactive pop for an actual pushed destination. Only
/// borrow its delegate while that destination hides the native Back bar.
private struct NativeCompactPopHelper: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NativeCompactPopController {
        NativeCompactPopController()
    }

    func updateUIViewController(_ controller: NativeCompactPopController, context: Context) {
        controller.activateIfCurrent()
    }

    static func dismantleUIViewController(_ controller: NativeCompactPopController, coordinator: ()) {
        controller.restore()
    }
}

private final class NativeCompactPopController: UIViewController, UIGestureRecognizerDelegate {
    private weak var borrowed: UIGestureRecognizer?
    private weak var previousDelegate: UIGestureRecognizerDelegate?
    private var wasEnabled = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        activateIfCurrent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        activateIfCurrent()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restore()
    }

    func activateIfCurrent() {
        guard let navigationController, navigationController.viewControllers.count > 1,
              let root = navigationController.topViewController?.viewIfLoaded,
              let helper = viewIfLoaded, helper.window != nil, helper.isDescendant(of: root),
              let pop = navigationController.interactivePopGestureRecognizer else { return }
        if pop.delegate !== self {
            if let previous = pop.delegate as? NativeCompactPopController {
                previous.restore()
            }
            borrowed = pop
            previousDelegate = pop.delegate
            wasEnabled = pop.isEnabled
            pop.delegate = self
        }
        pop.isEnabled = true
    }

    func restore() {
        guard let pop = borrowed else { return }
        if pop.delegate === self {
            pop.delegate = previousDelegate
            pop.isEnabled = wasEnabled
        }
        borrowed = nil
        previousDelegate = nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController, navigationController.viewControllers.count > 1,
              navigationController.transitionCoordinator == nil,
              let root = navigationController.topViewController?.viewIfLoaded,
              let helper = viewIfLoaded, helper.window != nil else { return false }
        return helper.isDescendant(of: root)
    }
}
#endif

// MARK: - 3. View 扩展

extension View {
    /// Restore the native gesture only where a custom Back button is used.
    @ViewBuilder
    func enableEdgeSwipeBack(_ hidesNativeBackBar: Bool) -> some View {
        #if os(iOS)
        if hidesNativeBackBar { self.background(NativeCompactPopHelper()) } else { self }
        #else
        self
        #endif
    }

    /// 紧凑导航栏修饰符 — 强制 inline 标题 + 隐藏大标题空间
    @ViewBuilder
    func compactNavigationBar() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
