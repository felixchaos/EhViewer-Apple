//
//  EhFloatingTabBar.swift
//  ehviewer apple
//
//  浮起玻璃导航条 — 取代 iPhone 上的系统 TabBar
//
//  仅用于 iPhone（compact 宽度）。iPad regular 与 macOS 保持 NavigationSplitView
//  的侧边栏：底部标签栏这个形态在大屏上是错的，横向空间应该给内容而不是导航。
//
//  自绘导航条会丢掉系统 TabView 的一些免费行为，这里逐项补回：
//    - 重复点击当前首页标签回到顶部 → 由当前窗口的首页列表处理
//    - 安全区避让 → 用 safeAreaInset 挂载，内容自动获得正确的底部内边距
//    - 无障碍 → 显式给出 label / traits，并保证 44pt 点按目标
//

#if os(iOS)

import SwiftUI
import UIKit

/// 让被推入的页面声明「这一屏不要底部导航条」。
///
/// 系统 TabView 有 `.toolbar(.hidden, for: .tabBar)`，自绘的浮条没有等价物。
/// 用 preference 从子视图向上传递：详情页、阅读器这类沉浸式页面挂一下即可，
/// 不需要把状态提到 MainTabView 再层层传下去。
struct EhHidesTabBarKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// A window's modal surfaces cover floating controls without reallocating
/// their safe-area inset. A retired surface can remove only its own claim.
@MainActor @Observable
final class EhFloatingTabBarOcclusion {
    private var owners: Set<UUID> = []

    var isObscured: Bool { !owners.isEmpty }

    func setObscured(_ obscured: Bool, owner: UUID) {
        if obscured, !owners.contains(owner) { owners.insert(owner) }
        else if !obscured, owners.contains(owner) { owners.remove(owner) }
    }
}

private struct EhFloatingTabBarOcclusionKey: EnvironmentKey {
    static let defaultValue: EhFloatingTabBarOcclusion? = nil
}

extension EnvironmentValues {
    var ehFloatingTabBarOcclusion: EhFloatingTabBarOcclusion? {
        get { self[EhFloatingTabBarOcclusionKey.self] }
        set { self[EhFloatingTabBarOcclusionKey.self] = newValue }
    }
}

private struct EhFloatingTabBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// End-of-scroll clearance for a retained NavigationStack whose native
    /// scroll viewport can extend behind the window's floating controls.
    var ehFloatingTabBarClearance: CGFloat {
        get { self[EhFloatingTabBarClearanceKey.self] }
        set { self[EhFloatingTabBarClearanceKey.self] = newValue }
    }
}

private struct EhFloatingTabBarTopKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private extension EnvironmentValues {
    var ehFloatingTabBarTop: CGFloat? {
        get { self[EhFloatingTabBarTopKey.self] }
        set { self[EhFloatingTabBarTopKey.self] = newValue }
    }
}

private struct EhPinnedBottomControlsClearance: ViewModifier {
    @Environment(\.ehFloatingTabBarTop) private var tabTop
    @Environment(\.ehFloatingTabBarClearance) private var maximum
    @State private var boundary: CGFloat?
    let enabled: Bool

    func body(content: Content) -> some View {
        let overlap = if enabled, let tabTop, let boundary {
            min(maximum, max(0, boundary - tabTop))
        } else {
            CGFloat.zero
        }
        content
            .padding(.bottom, overlap)
            // Read the boundary outside the padding, so moving the controls
            // out of the overlap cannot feed back and remove their clearance.
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { boundary = $0 }
    }
}

extension View {
    /// Some retained NavigationStacks extend into the tab inset. A pinned
    /// control uses just the overlap the window's native inset did not reserve.
    func ehKeepsPinnedBottomControlsAboveTabs(_ enabled: Bool) -> some View {
        modifier(EhPinnedBottomControlsClearance(enabled: enabled))
    }
}

private struct EhTabBarDriverActiveKey: EnvironmentKey {
    static let defaultValue = true
}

private extension EnvironmentValues {
    var ehTabBarDriverActive: Bool {
        get { self[EhTabBarDriverActiveKey.self] }
        set { self[EhTabBarDriverActiveKey.self] = newValue }
    }
}

extension View {
    /// Retained background stacks keep their routes but cannot hide active navigation.
    func ehTabBarDriver(active: Bool) -> some View {
        environment(\.ehTabBarDriverActive, active)
            .transformPreference(EhHidesTabBarKey.self) { hides in
                if !active { hides = false }
            }
    }

    /// A retained route may suspend its own driver without enabling an inactive parent tab.
    func ehSuspendTabBarDriver(_ suspended: Bool) -> some View {
        modifier(EhSuspendTabBarDriverModifier(suspended: suspended))
    }

    /// 在这一屏隐藏底部浮起导航条
    func ehHidesTabBar(_ hidden: Bool = true) -> some View {
        preference(key: EhHidesTabBarKey.self, value: hidden)
    }
}

private struct EhSuspendTabBarDriverModifier: ViewModifier {
    @Environment(\.ehTabBarDriverActive) private var parentActive
    let suspended: Bool

    func body(content: Content) -> some View {
        content.ehTabBarDriver(active: parentActive && !suspended)
    }
}

struct EhFloatingTabBar<Tab: Hashable>: View {
    struct Item {
        let value: Tab
        let title: String
        let symbol: String
        let selectedSymbol: String

        init(value: Tab, title: String, symbol: String, selectedSymbol: String? = nil) {
            self.value = value
            self.title = title
            self.symbol = symbol
            self.selectedSymbol = selectedSymbol ?? symbol + ".fill"
        }
    }

    let items: [Item]
    @Binding var selection: Tab
    /// 重复点击当前项时回调（用于回到顶部）
    var onReselect: ((Tab) -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.value) { item in
                let isSelected = selection == item.value
                Button {
                    if isSelected {
                        onReselect?(item.value)
                    } else {
                        selection = item.value
                        Haptics.tap()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? item.selectedSymbol : item.symbol)
                            .font(.system(size: 19, weight: .regular))
                            .symbolRenderingMode(.hierarchical)
                        Text(item.title)
                            .font(EhFont.tiny)
                    }
                    .foregroundStyle(isSelected ? EhColor.accent : EhColor.secondaryLabel)
                    .frame(maxWidth: .infinity)
                    .frame(height: EhSize.tabBarHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(height: EhSize.tabBarHeight)
        .ehGlass(cornerRadius: EhSize.tabBarRadius)
        .padding(.horizontal, EhSize.tabBarSideInset)
        .padding(.bottom, EhSize.tabBarBottomInset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-floating-tabs")
    }
}

extension View {
    /// 把浮起导航条挂到底部安全区。
    ///
    /// 用 `safeAreaInset` 而不是 `overlay`：前者会把导航条的高度计入内容的安全区，
    /// 列表滚到底时最后一行不会被导航条盖住，也不需要在每个页面手工加 padding。
    func ehFloatingTabBar<Tab: Hashable>(
        items: [EhFloatingTabBar<Tab>.Item],
        selection: Binding<Tab>,
        isEnabled: Bool = true,
        obscuresControls: Bool = false,
        onReselect: ((Tab) -> Void)? = nil
    ) -> some View {
        modifier(EhFloatingTabBarModifier(items: items, selection: selection, isEnabled: isEnabled,
                                          obscuresControls: obscuresControls, onReselect: onReselect))
    }
}


/// Holds only the active scroll driver's decision for this window. Inactive
/// retained tabs cannot clear another list's decision when they disappear.
@MainActor @Observable
final class EhTabBarScrollVisibility {
    private struct Hidden: Equatable {
        let owner: UUID
        let fillsWindow: Bool
    }

    private var hidden: Hidden?
    var hiddenOwner: UUID? { hidden?.owner }
    var fillsWindow: Bool { hidden?.fillsWindow == true }

    func setHidden(_ shouldHide: Bool, owner: UUID, fillsWindow: Bool = false) {
        if shouldHide {
            let next = Hidden(owner: owner, fillsWindow: fillsWindow)
            if hidden != next { hidden = next }
        } else if hiddenOwner == owner {
            hidden = nil
        }
    }

    func reset() {
        if hidden != nil { hidden = nil }
    }
}

private struct EhTabBarScrollVisibilityKey: EnvironmentKey {
    static let defaultValue: EhTabBarScrollVisibility? = nil
}

extension EnvironmentValues {
    var ehTabBarScrollVisibility: EhTabBarScrollVisibility? {
        get { self[EhTabBarScrollVisibilityKey.self] }
        set { self[EhTabBarScrollVisibilityKey.self] = newValue }
    }
}

extension View {
    /// Hide when advancing through a list and reveal on reverse scrolling.
    func ehTabBarAutoHide(enabled: Bool = true, fillsWindow: Bool = false) -> some View {
        modifier(EhTabBarAutoHideModifier(enabled: enabled, fillsWindow: fillsWindow))
    }
}

extension View {
    /// Keep the normal status-bar boundary and horizontal workspace boundary;
    /// only the active collapsed Browse surface can extend past the top inset.
    func ehWorkspaceChromeClip(topOverflow: CGFloat, bottomOverflow: CGFloat) -> some View {
        modifier(EhWorkspaceChromeClipModifier(topOverflow: topOverflow, bottomOverflow: bottomOverflow))
    }
}

private struct EhWorkspaceChromeClipModifier: ViewModifier {
    let topOverflow: CGFloat
    let bottomOverflow: CGFloat
    @Environment(\.ehTabBarScrollVisibility) private var visibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let fillsWindow = visibility?.fillsWindow == true
        content.clipShape(EhWorkspaceChromeClipShape(topOverflow: fillsWindow ? topOverflow : 0,
                                                     bottomOverflow: bottomOverflow))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: fillsWindow)
    }
}

private struct EhWorkspaceChromeClipShape: Shape {
    var topOverflow: CGFloat
    let bottomOverflow: CGFloat

    var animatableData: CGFloat {
        get { topOverflow }
        set { topOverflow = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - topOverflow,
                    width: rect.width, height: rect.height + topOverflow + bottomOverflow))
    }
}

private struct WorkspaceChromeScrollSample: Equatable {
    let offset: CGFloat
    let viewport: CGSize
    let insets: UIEdgeInsets

    init(rawOffset: CGFloat, viewport: CGSize, contentHeight: CGFloat, insets: UIEdgeInsets) {
        self.viewport = viewport
        self.insets = insets
        let limit = max(0, contentHeight + insets.top + insets.bottom - viewport.height)
        // Releasing overscroll is not a reverse drag.
        offset = min(max(0, rawOffset + insets.top), limit)
    }

    func sameLayout(as other: Self) -> Bool {
        abs(viewport.height - other.viewport.height) < 1 &&
            abs(viewport.width - other.viewport.width) < 1 &&
            abs(insets.top - other.insets.top) < 1 && abs(insets.bottom - other.insets.bottom) < 1
    }
}

private struct EhTabBarAutoHideModifier: ViewModifier {
    let enabled: Bool
    let fillsWindow: Bool
    @Environment(\.ehTabBarDriverActive) private var driverIsActive
    @Environment(\.ehTabBarScrollVisibility) private var visibility
    @Environment(\.ehFloatingTabBarClearance) private var tabBarClearance
    @State private var owner = UUID()
    // Per-input bookkeeping is not view state. Only a changed visibility
    // decision should invalidate the surrounding SwiftUI chrome.
    private final class Movement {
        var lastOffset: CGFloat?
        var isUserScrolling = false
    }
    @State private var movement = Movement()

    private var active: Bool {
        enabled && driverIsActive && visibility != nil && (fillsWindow || tabBarClearance > 0)
    }

    private var usesNativeScrollGeometry: Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled,
           ProcessInfo.processInfo.environment["EH_FIXTURE_LEGACY_CHROME_SCROLL"] == "1" { return false }
        #endif
        if #available(iOS 18, *) { return true }
        return false
    }

    func body(content: Content) -> some View {
        scrollingContent(content)
            .onChange(of: active) { _, _ in clear() }
            .onDisappear {
                // Preserve the retained viewport behind detail during a pop.
                if fillsWindow && active { resetMovement() }
                else { clear() }
            }
    }

    @ViewBuilder
    private func scrollingContent(_ content: Content) -> some View {
        if #available(iOS 18, *), usesNativeScrollGeometry {
            content.onScrollGeometryChange(for: WorkspaceChromeScrollSample.self) { geometry in
                WorkspaceChromeScrollSample(rawOffset: geometry.contentOffset.y, viewport: geometry.containerSize,
                                            contentHeight: geometry.contentSize.height,
                                            insets: UIEdgeInsets(top: geometry.contentInsets.top, left: 0,
                                                                 bottom: geometry.contentInsets.bottom, right: 0))
            } action: { old, next in
                recordSample(from: old, to: next, userInitiated: movement.isUserScrolling)
            }
            .onScrollPhaseChange { _, phase in
                movement.isUserScrolling = phase == .interacting || phase == .decelerating
                if !movement.isUserScrolling { movement.lastOffset = nil }
            }
        } else {
            content.overlay {
                if active {
                    WorkspaceLegacyChromeScroll { old, next, userInitiated in
                        recordSample(from: old, to: next, userInitiated: userInitiated)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func recordSample(from old: WorkspaceChromeScrollSample, to next: WorkspaceChromeScrollSample,
                              userInitiated: Bool) {
        let offset = next.offset
        let previous = old.offset
        let viewportChanged = !next.sameLayout(as: old)
        guard active else { return }
        if offset < 40, !viewportChanged {
            movement.lastOffset = offset
            visibility?.setHidden(false, owner: owner)
            return
        }
        // Ignore programmatic reselect/restore and layout shifts caused by
        // collapsing the header or changing the container's insets.
        guard userInitiated && !viewportChanged else {
            movement.lastOffset = offset
            return
        }
        // Seed a movement anchor before gating on distance. A short, slow
        // reverse drag may update by only a few points per frame; comparing
        // each sample to the prior frame would never reach the threshold.
        if movement.lastOffset == nil { movement.lastOffset = previous }
        let delta = offset - (movement.lastOffset ?? previous)
        guard abs(delta) > 12 else { return }
        movement.lastOffset = offset
        visibility?.setHidden(delta > 0, owner: owner, fillsWindow: fillsWindow)
    }

    private func resetMovement() {
        movement.lastOffset = nil
        movement.isUserScrolling = false
    }

    private func clear() {
        resetMovement()
        visibility?.setHidden(false, owner: owner)
    }
}

/// iOS 17 has no SwiftUI scroll phase API. Observe the existing UIKit
/// viewport instead; do not add a recognizer or change its delegate.
private struct WorkspaceLegacyChromeScroll: UIViewRepresentable {
    let report: (WorkspaceChromeScrollSample, WorkspaceChromeScrollSample, Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.report = report
        probe.scheduleBinding()
    }

    static func dismantleUIView(_ probe: Probe, coordinator: ()) {
        probe.report = nil
        probe.disconnect()
    }

    final class Probe: UIView {
        var report: ((WorkspaceChromeScrollSample, WorkspaceChromeScrollSample, Bool) -> Void)?
        private weak var scroll: UIScrollView?
        private var observation: NSKeyValueObservation?
        private var previous: WorkspaceChromeScrollSample?
        private var bindingScheduled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { scheduleBinding() }
            else { disconnect() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if scroll == nil { scheduleBinding() }
        }

        func scheduleBinding() {
            guard window != nil, !bindingScheduled, report != nil else { return }
            bindingScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                bindingScheduled = false
                bind()
            }
        }

        private func bind() {
            guard report != nil, let candidate = WorkspaceNativeScrollViewport.resolve(from: self) else {
                disconnect()
                return
            }
            guard scroll !== candidate else { return }
            disconnect()
            scroll = candidate
            previous = sample(candidate)
            observation = candidate.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.scrollDidMove(view) }
            }
        }

        func disconnect() {
            observation = nil
            previous = nil
            scroll = nil
        }

        private func sample(_ view: UIScrollView) -> WorkspaceChromeScrollSample {
            WorkspaceChromeScrollSample(rawOffset: view.contentOffset.y, viewport: view.bounds.size,
                                        contentHeight: view.contentSize.height, insets: view.adjustedContentInset)
        }

        private func scrollDidMove(_ view: UIScrollView) {
            guard view === scroll, view.window === window, let old = previous else { return }
            let next = sample(view)
            previous = next
            guard old != next else { return }
            report?(old, next, view.isDragging || view.isDecelerating)
        }
    }
}

private struct EhHomeReselectKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    /// The floating tab bar and Browse Home share this signal only within a window.
    var ehHomeReselect: UUID? {
        get { self[EhHomeReselectKey.self] }
        set { self[EhHomeReselectKey.self] = newValue }
    }
}

/// Only the root Browse Home list opts in; retained inactive tabs never scroll.
struct EhCompactHomeScrollOnReselect: ViewModifier {
    static let topAnchor = "eh-compact-home-list-top"
    var enabled = true
    @Environment(\.ehTabBarDriverActive) private var isActive
    @Environment(\.ehHomeReselect) private var reselect

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: reselect) { _, _ in
                guard enabled, isActive else { return }
                // Scroll the current list without changing its identity, source or request state.
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo(Self.topAnchor, anchor: .top)
                }
            }
        }
    }
}

private struct EhFloatingTabBarModifier<Tab: Hashable>: ViewModifier {
    let items: [EhFloatingTabBar<Tab>.Item]
    @Binding var selection: Tab
    let isEnabled: Bool
    let obscuresControls: Bool
    var onReselect: ((Tab) -> Void)?

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHiddenByDestination = false
    @State private var tabTop: CGFloat?
    @State private var occlusion = EhFloatingTabBarOcclusion()
    @State private var scrollVisibility = EhTabBarScrollVisibility()

    // The wide shell has no floating tabs, but Browse still uses this
    // visibility owner for its search row and category controls.
    private var enablesScrollChrome: Bool { !voiceOverEnabled }
    private var tabsAreObscured: Bool { obscuresControls || occlusion.isObscured }
    private var shouldHide: Bool {
        !isEnabled || isHiddenByDestination || (enablesScrollChrome && scrollVisibility.hiddenOwner != nil)
    }

    func body(content: Content) -> some View {
        let reservedHeight = EhSize.tabBarHeight + EhSize.tabBarBottomInset
        let compactTabsVisible = !shouldHide
        let controlsObscured = tabsAreObscured
        content
            .environment(\.ehFloatingTabBarClearance, isEnabled ? reservedHeight : 0)
            .environment(\.ehFloatingTabBarTop, compactTabsVisible ? tabTop : nil)
            .environment(\.ehTabBarScrollVisibility, enablesScrollChrome ? scrollVisibility : nil)
            .environment(\.ehFloatingTabBarOcclusion, occlusion)
            .onPreferenceChange(EhHidesTabBarKey.self) { hidden in
                // A destination can hide the tab bar independently of
                // the underlying Browse list's retained scroll/chrome state.
                isHiddenByDestination = hidden
            }
            .onChange(of: selection) { _, _ in scrollVisibility.reset() }
            .onChange(of: enablesScrollChrome) { _, _ in scrollVisibility.reset() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if compactTabsVisible {
                    Group {
                        if controlsObscured {
                            // Keep scroll geometry, but remove the buttons from
                            // both hit testing and the accessibility hierarchy.
                            Color.clear
                                .frame(height: reservedHeight)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        } else {
                            EhFloatingTabBar(items: items, selection: $selection, onReselect: onReselect)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { tabTop = $0 }
                }
            }
            // 键盘弹出时不要把导航条顶起来——它应该留在原地被键盘盖住。
            // 必须作用在 safeAreaInset 的**结果**上：被键盘推动的是这个容器，
            // 加在内层的浮条自身没有效果。
            // Only while there is a bar: without one (the iOS shell has none) this would stop
            // every page from avoiding the keyboard, hiding inputs such as the comment composer.
            .ignoresSafeArea(.keyboard, edges: isEnabled ? .bottom : [])
            .background {
                EhColor.background.ignoresSafeArea(.container, edges: .bottom)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: shouldHide)
    }
}

#else
import SwiftUI

extension View {
    // The Mac shell has no floating tab bar.
    func ehSuspendTabBarDriver(_ suspended: Bool) -> some View { self }
}

#endif
