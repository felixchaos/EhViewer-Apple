//
//  EhPageHeader.swift
//  ehviewer apple
//
//  紧凑页头 — 标题与动作同一行
//
//  此前用系统的 `.navigationBarTitleDisplayMode(.large)`：它会先留一条空的
//  导航栏带（约 44pt），再在下面放大标题（约 52pt），动作按钮浮在那条空带里。
//  于是标题左边、按钮下面各有一大块什么都没有的区域——下载、历史、我的
//  三屏顶部的空白就是这么来的，加起来白白吃掉近百点垂直空间。
//
//  设计稿是「标题 + 动作」并排一行，直接压在状态栏下方。这里就照这个做，
//  并把系统导航栏隐藏掉，避免两套标题叠在一起。
//

import SwiftUI

struct EhPageHeader<Trailing: View>: View {
    let title: String
    /// 标题下方的一行小字（如「云端同步 · 2 分钟前」）
    var subtitle: String? = nil
    /// 选择模式等状态下禁用左侧的抽屉按钮（返回由外壳决定，页面不禁用）。
    var navigationDisabled = false
    @ViewBuilder var trailing: () -> Trailing
    #if os(iOS)
    @Environment(\.ehSceneChrome) private var sceneChrome
    #endif

    private var scopeTags: [String] {
        #if os(iOS)
        sceneChrome?.scopeTags ?? []
        #else
        []
        #endif
    }

    private var hasSceneNavigation: Bool {
        #if os(iOS)
        sceneChrome != nil
        #else
        false
        #endif
    }

    // Android Toolbar (scene_toolbar.xml, docs/android-spec/theme.md §5): one 56pt row on
    // `toolbarColor`, white navigation icon, 20pt medium title and white actions
    // (ThemeOverlay.AppCompat.Dark.ActionBar). The page draws only this row.
    var body: some View {
        HStack(spacing: 0) {
            #if os(iOS)
            EhSceneNavigationButton(drawerDisabled: navigationDisabled, toolbar: true)
            #endif
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 20, weight: .medium))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("scene-title")
                if !scopeTags.isEmpty || subtitle != nil {
                    HStack(spacing: 6) {
                        // A pushed tag search names its scope here, in the page's one header.
                        if !scopeTags.isEmpty {
                            Text(scopeTags.joined(separator: " · "))
                                .accessibilityIdentifier("workspace-tags")
                        }
                        if let subtitle { Text(subtitle) }
                    }
                    .font(EhFont.footnote)
                    .foregroundStyle(EhColor.onToolbar.opacity(0.7))
                    .lineLimit(1)
                }
            }
            // The title starts 72dp from the edge, 16dp after the 56dp navigation button.
            .padding(.leading, hasSceneNavigation ? 16 : EhSpacing.page)

            Spacer(minLength: 8)

            // ActionMenuView: 48dp action buttons flush with the end.
            HStack(spacing: 0) {
                trailing()
            }
            .font(.system(size: 17))
            .buttonStyle(EhToolbarButtonStyle())
            .padding(.trailing, 4)
        }
        .foregroundStyle(EhColor.onToolbar)
        .tint(EhColor.onToolbar)
        .frame(minHeight: 56)
        .background(EhColor.toolbar)
        // No elevation: `shadow_bottom`, an 8dp #38000000 gradient, lies over the content below.
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 8)
                .offset(y: 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .zIndex(1)
    }
}

/// A Toolbar action: a 48dp wide, toolbar-high touch target around its 24dp icon.
struct EhToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 48, minHeight: 56)
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.5)
    }
}

extension EhPageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

extension View {
    /// Keep the header anchored when an empty/loading body has no flexible content.
    func ehTopAlignedPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 用紧凑页头替代系统大标题。
    ///
    /// 必须同时隐藏系统导航栏，否则会出现「空的导航栏带 + 自绘标题」两层。
    func ehCompactHeader() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// A system navigation bar dressed as the Android Toolbar: `toolbarColor`
    /// with a white title (pages that keep a NavigationStack, such as Settings).
    func ehToolbarNavigationBar() -> some View {
        #if os(iOS)
        self.toolbarBackground(EhColor.toolbar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        #else
        self
        #endif
    }
}
