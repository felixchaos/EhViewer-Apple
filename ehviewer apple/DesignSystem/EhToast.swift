//
//  EhToast.swift
//  ehviewer apple
//
//  轻提示 — 对齐 Android BaseScene.showTip
//
//  收藏、下载这类动作在 Android 上都会弹一条 Toast（「已添加至收藏」
//  「已添加至下载列表」）。iOS 端此前只有一次触感反馈：动作其实执行了，
//  但屏幕上什么都不变，用起来就是「点了没反应」。
//
//  这里补一条 Android Toast 样式的提示，2 秒后自动消失。
//

import SwiftUI

@Observable
@MainActor
final class EhToastCenter {
    static let shared = EhToastCenter()

    struct Toast: Equatable {
        /// Android's Toast looks the same for every outcome; the kind is kept for callers' checks.
        enum Kind { case success, failure, info }
        let text: String
        let kind: Kind
        /// 同样的文字连续弹两次也要能重新计时，用序号区分
        let seq: Int
    }

    private(set) var current: Toast?
    private var seq = 0
    private var dismissTask: Task<Void, Never>?

    init() {}

    func show(_ text: String, kind: Toast.Kind = .info) {
        seq += 1
        current = Toast(text: text, kind: kind, seq: seq)
        dismissTask?.cancel()
        let mySeq = seq
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.current?.seq == mySeq else { return }
            self.current = nil
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        current = nil
    }
}

/// 便捷入口：`EhToast.success("已添加至收藏")`
enum EhToast {
    @MainActor static func success(_ text: String, in center: EhToastCenter = .shared) {
        Haptics.success()
        center.show(text, kind: .success)
    }

    @MainActor static func failure(_ text: String, in center: EhToastCenter = .shared) {
        Haptics.error()
        center.show(text, kind: .failure)
    }

    @MainActor static func info(_ text: String) {
        EhToastCenter.shared.show(text)
    }
}

private struct EhToastHost: ViewModifier {
    let center: EhToastCenter
    let dismissOnTap: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                // Android Toast: plain 14sp text on an opaque inverse surface, no icon.
                Text(toast.text)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.onSnackbar)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(EhColor.snackbar, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                    .padding(.horizontal, 24)
                    // Toast.getYOffset: 64dp above the bottom; the shell has no bottom bar.
                    .padding(.bottom, 64)
                    .transition(.opacity)
                    .onTapGesture { center.dismiss() }
                    .allowsHitTesting(dismissOnTap)
            }
        }
        // 提示是纯反馈，不该拦住下面的列表
        .animation(.easeInOut(duration: 0.2), value: center.current)
    }
}

extension View {
    /// Use the same feedback rendering for the root or a presentation that
    /// owns feedback independently of the covered workspace.
    @MainActor func ehToastHost(
        center: EhToastCenter = .shared,
        dismissOnTap: Bool = true
    ) -> some View {
        modifier(EhToastHost(center: center, dismissOnTap: dismissOnTap))
    }
}
