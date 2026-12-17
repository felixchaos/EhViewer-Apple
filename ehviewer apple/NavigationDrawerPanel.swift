#if os(iOS)
import SwiftUI
import EhSettings

/// What the navigation drawer's controls do. The shell keeps one for its lifetime and hands it its
/// latest handlers on each pass, so the drawer's inputs compare equal across the shell's passes.
@MainActor
final class NavigationDrawerActions {
    struct Handlers {
        /// The avatar: the avatar's editor when signed in, sign-in otherwise.
        var openAvatar: () -> Void = {}
        /// The header picture's editor.
        var openBackdrop: () -> Void = {}
        /// The account name: the account page.
        var openProfile: () -> Void = {}
        /// A menu row (MainActivity.onNavigationItemSelected).
        var select: (MainTab) -> Void = { _ in }
        /// The quota's refresh button.
        var refreshQuota: () -> Void = {}
    }

    fileprivate private(set) var handlers = Handlers()

    func update(_ handlers: Handlers) { self.handlers = handlers }
}

/// MainActivity's NavigationView (activity_main.xml): the account header (nav_header_main.xml),
/// the menu (nav_drawer_main.xml), the image quota (LimitsCountView) and the theme strip under it.
/// It is built when the drawer comes out (`LeftDrawerLayer`). Its inputs are plain values and
/// long-lived objects, so once built its body runs again only when one of them, or the account or
/// header picture it reads, changes: not for the shell's own passes, a drag's frames or the slide.
struct NavigationDrawerPanel: View {
    let width: CGFloat
    /// The status bar height over the drawer: the header picture reaches up under it.
    let topInset: CGFloat
    let headerHeight: CGFloat
    let selection: MainTab?
    let theme: EhAppTheme
    let visibleScheme: ColorScheme
    let showsQuota: Bool
    let quota: DrawerImageQuota
    let actions: NavigationDrawerActions

    var body: some View {
        let _ = EhBodyCounter.count("NavigationDrawerPanel")
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    DrawerAccountHeader(topInset: topInset, height: headerHeight, actions: actions)
                    // NavigationView's menu starts 8dp under the header.
                    VStack(spacing: 0) {
                        ForEach(MainTab.androidDrawerTabs, id: \.self) { tab in
                            DrawerMenuRow(tab: tab, selected: selection == tab, actions: actions)
                        }
                    }
                    .padding(.top, 8)
                }
            }
            // The header picture draws above the scroll view, under the status bar.
            .scrollClipDisabled()
            .accessibilityIdentifier("adaptive-tab-sidebar")
            if showsQuota && AccountProfileStore.shared.isSignedIn {
                DrawerImageQuotaView(state: quota) { actions.handlers.refreshQuota() }
            }
            // The switch-theme strip: a plain TextView (14sp) naming the current theme,
            // `colorAccent` on white in light and `colorPrimary` on the window colour in dark
            // and black (both what `accent` resolves to), at least 48 high
            // (activity_main.xml, MainActivity.java:419-431, getThemeText).
            Button {
                AppSettings.shared.theme = theme.drawerSuccessor(visibleScheme: visibleScheme).rawValue
            } label: {
                Text(themeText)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.accent)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("android-navigation-theme")
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(EhColor.windowBackground)
        // NavigationView draws under a translucent status bar: the header shows through
        // the system's dim scrim (insetForeground #44000000), not `colorPrimaryDark`.
        .overlay(alignment: .top) {
            Color(white: 0, opacity: 0x44 / 255.0)
                .frame(height: topInset)
                .offset(y: -topInset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// MainActivity.getThemeText: 亮色主题 / 暗色主题 / 黑色主题 for the theme on screen.
    private var themeText: String {
        switch theme {
        case .light: "亮色主题"
        case .dark: "暗色主题"
        case .black: "黑色主题"
        case .system: visibleScheme == .dark ? "暗色主题" : "亮色主题"
        }
    }
}

/// nav_header_main.xml: the avatar and the account name over the header picture.
private struct DrawerAccountHeader: View {
    let topInset: CGFloat
    let height: CGFloat
    let actions: NavigationDrawerActions

    var body: some View {
        let _ = EhBodyCounter.count("DrawerAccountHeader")
        let account = AccountProfileStore.shared
        let backdrop = DrawerBackdrop.shared
        VStack(alignment: .leading, spacing: 16) {
            Button {
                actions.handlers.openAvatar()
            } label: {
                // MainActivity.updateProfile: `default_avatar` until a picture is set.
                Group {
                    if account.avatar == nil {
                        Image("default_avatar").resizable()
                    } else {
                        LocalAccountAvatar(bytes: account.avatar, size: 64)
                    }
                }
                .frame(width: 64, height: 64)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(account.isSignedIn ? "编辑头像" : "登录")
            .accessibilityValue(account.avatar == nil ? "默认头像" : "本地头像")
            .accessibilityIdentifier("android-drawer-account-avatar")

            if account.isSignedIn {
                Button {
                    actions.handlers.openProfile()
                } label: {
                    // nav_header_main.xml: white, `text_small` (14sp).
                    Text(account.displayTitle)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("android-drawer-account-name")
            } else {
                // Signed out, MainActivity never sets the name: the empty TextView keeps its
                // one 14sp line under the avatar.
                Text(" ")
                    .font(.system(size: 14))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 32)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        // nav_header_main.xml is 160dp tall including Android's 24dp status bar,
        // which here is the drawer's own top inset above this frame.
        .frame(height: height, alignment: .bottom)
        .background {
            Button { actions.handlers.openBackdrop() } label: {
                // Android's header is an ImageView, centerCrop: `sadpanda_low_poly`
                // unless the user picked a picture.
                GeometryReader { geometry in
                    Group {
                        if let image = backdrop.image {
                            Image(uiImage: image).resizable()
                        } else {
                            Image("SadpandaLowPoly").resizable()
                        }
                    }
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height + topInset)
                    .clipped()
                    .offset(y: -topInset)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更换侧栏背景")
            .accessibilityValue(backdrop.image == nil ? "默认背景" : "本地背景")
            .accessibilityIdentifier("android-drawer-background")
        }
    }
}

/// One item of nav_drawer_main.xml.
private struct DrawerMenuRow: View {
    let tab: MainTab
    let selected: Bool
    let actions: NavigationDrawerActions

    var body: some View {
        Button {
            actions.handlers.select(tab)
        } label: {
            // Material NavigationView (nav_drawer_main.xml): 48 high, 14sp medium, icon 22
            // and title 60 from the edge (shot light/10); the checked item is `colorPrimary`
            // on a 12% `colorPrimary` shape inset 8 by 4.
            Label {
                Text(tab.androidDrawerTitle)
            } icon: {
                EhDrawableIcon(tab.androidDrawerIcon)
            }
                .labelStyle(EhDrawerItemLabelStyle(selected: selected))
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(EhColor.primary.opacity(selected ? 0.12 : 0))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("adaptive-tab-sidebar-item-\(tab)")
    }
}

/// The drawer item: icon and title coloured apart, the icon left out of
/// accessibility as a plain Label leaves it.
private struct EhDrawerItemLabelStyle: LabelStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            // Unselected icons take the text colour (itemIconTint).
            configuration.icon
                .foregroundStyle(selected ? EhColor.primary : EhColor.textPrimary)
                .accessibilityHidden(true)
            configuration.title
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? EhColor.primary : EhColor.textPrimary)
        }
        .padding(.leading, 14)
    }
}
#endif
