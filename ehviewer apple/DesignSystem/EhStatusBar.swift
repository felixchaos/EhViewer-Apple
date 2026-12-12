//
//  EhStatusBar.swift
//  ehviewer apple
//
//  Android paints `colorPrimaryDark` under the status bar (#00796B / #212121 /
//  #000000) and keeps the bar's light icons in every theme. SwiftUI only has a
//  colour scheme, which gives dark icons on the light theme, so the workspace
//  asks UIKit for light content itself.
//

import SwiftUI
#if os(iOS)
import UIKit
import ObjectiveC
#endif

/// `colorPrimaryDark` filling the status bar inset above the view's top edge.
struct EhStatusBarStrip: View {
    var body: some View {
        EhColor.statusBar
            .frame(height: 0)
            .background(EhColor.statusBar, ignoresSafeAreaEdges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#if os(iOS)
extension View {
    /// Light status bar content while this view is in its window (the workspace, onboarding).
    func ehLightStatusBar() -> some View { modifier(EhLightStatusBarModifier()) }
}

private struct EhLightStatusBarModifier: ViewModifier {
    @State private var window = EhStatusBarWindow()

    func body(content: Content) -> some View {
        content
            .background {
                WorkspaceNativeWindowProbe { window.attach($0) }
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onDisappear { window.attach(nil) }
    }
}

/// Holds the window whose status bar this workspace styles.
@MainActor
private final class EhStatusBarWindow {
    private weak var window: UIWindow?

    func attach(_ next: UIWindow?) {
        guard next !== window else { return }
        if let window { EhStatusBarStyle.setLightContent(false, in: window) }
        window = next
        if let next { EhStatusBarStyle.setLightContent(true, in: next) }
    }
}

/// SwiftUI owns the window's root hosting controller, so its status bar style is
/// overridden on that controller's class: light content for windows showing the
/// workspace, the original answer everywhere else (login, onboarding).
/// `prefersStatusBarHidden` is untouched, so the reader's full screen still works.
@MainActor
enum EhStatusBarStyle {
    /// Holders per window: onboarding hands the window to the workspace, and the order in which
    /// one appears and the other disappears is SwiftUI's, so each holder counts.
    private static let lightWindows = NSMapTable<UIWindow, NSNumber>.weakToStrongObjects()
    private static var patchedClasses = Set<ObjectIdentifier>()

    static func setLightContent(_ light: Bool, in window: UIWindow) {
        let holders = (lightWindows.object(forKey: window)?.intValue ?? 0) + (light ? 1 : -1)
        if holders > 0 { lightWindows.setObject(NSNumber(value: holders), forKey: window) }
        else { lightWindows.removeObject(forKey: window) }
        guard let root = window.rootViewController else { return }
        patch(type(of: root))
        root.setNeedsStatusBarAppearanceUpdate()
    }

    private static func wantsLightContent(_ controller: UIViewController) -> Bool {
        guard let window = controller.viewIfLoaded?.window else { return false }
        return lightWindows.object(forKey: window) != nil
    }

    private static func patch(_ cls: AnyClass) {
        guard patchedClasses.insert(ObjectIdentifier(cls)).inserted else { return }

        let styleSelector = #selector(getter: UIViewController.preferredStatusBarStyle)
        typealias StyleGetter = @convention(c) (AnyObject, Selector) -> Int
        if let method = class_getInstanceMethod(cls, styleSelector) {
            let original = unsafeBitCast(method_getImplementation(method), to: StyleGetter.self)
            let replacement: @convention(block) (AnyObject) -> Int = { object in
                if let controller = object as? UIViewController,
                   MainActor.assumeIsolated({ wantsLightContent(controller) }) {
                    return UIStatusBarStyle.lightContent.rawValue
                }
                return original(object, styleSelector)
            }
            class_replaceMethod(cls, styleSelector, imp_implementationWithBlock(replacement),
                                method_getTypeEncoding(method))
        }

        // A child (a navigation stack's controller) would otherwise answer for the root.
        let childSelector = #selector(getter: UIViewController.childForStatusBarStyle)
        typealias ChildGetter = @convention(c) (AnyObject, Selector) -> UIViewController?
        if let method = class_getInstanceMethod(cls, childSelector) {
            let original = unsafeBitCast(method_getImplementation(method), to: ChildGetter.self)
            let replacement: @convention(block) (AnyObject) -> UIViewController? = { object in
                if let controller = object as? UIViewController,
                   MainActor.assumeIsolated({ wantsLightContent(controller) }) {
                    return nil
                }
                return original(object, childSelector)
            }
            class_replaceMethod(cls, childSelector, imp_implementationWithBlock(replacement),
                                method_getTypeEncoding(method))
        }
    }
}
#endif
