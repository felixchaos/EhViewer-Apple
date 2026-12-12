//
//  EhWindowMetrics.swift
//  ehviewer apple
//
//  Android's width-dependent dimensions, resolved from the window the way its resource
//  qualifiers resolve them. Android has no separate tablet UI: a tablet shows the phone's
//  scenes and drawers, and only resources under `values-sw600dp`, `values-sw720dp-land`,
//  `values-large`, `values-land` … change (shots/android-tablet/index.md). This is the one
//  place those rules live; views read the resolved values from `\.ehWindowMetrics`, never
//  the window size.
//
//  Qualifiers are matched on the window, not the device: a split-view window narrower than
//  600pt gets the phone values, as Android multi-window does with its per-window
//  Configuration. One point is one dp.
//

import SwiftUI

nonisolated struct EhWindowMetrics: Equatable, Sendable {
    /// Configuration.screenWidthDp / screenHeightDp: the whole window.
    let width: CGFloat
    let height: CGFloat

    init(width: CGFloat, height: CGFloat) {
        self.width = max(0, width)
        self.height = max(0, height)
    }

    init(size: CGSize) { self.init(width: size.width, height: size.height) }

    /// A 393 × 852 phone in portrait, until the window has been measured.
    static let phone = EhWindowMetrics(width: 393, height: 852)

    // MARK: Qualifiers

    /// `smallestScreenWidthDp` (the `swNNNdp` qualifiers).
    var smallestWidth: CGFloat { min(width, height) }
    /// The `land` qualifier.
    var isLandscape: Bool { width > height }
    /// `values-sw600dp`.
    var isSw600: Bool { smallestWidth >= 600 }
    /// `values-sw720dp-land`.
    var isSw720Land: Bool { smallestWidth >= 720 && isLandscape }

    /// Configuration.SCREENLAYOUT_SIZE_*, for the `large` / `xlarge` qualifiers: at least
    /// 960 × 720 dp is xlarge, 640 × 480 dp large. A `large` resource also serves xlarge.
    enum ScreenSize: Int, Comparable, Sendable {
        case normal, large, xlarge
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var screenSize: ScreenSize {
        let long = max(width, height), short = smallestWidth
        if long >= 960 && short >= 720 { return .xlarge }
        if long >= 640 && short >= 480 { return .large }
        return .normal
    }

    // MARK: App dimens (app/src/main/res/values*/dimens.xml)

    /// `keyline_margin`: 16, 24 from sw600dp.
    var keylineMargin: CGFloat { isSw600 ? 24 : 16 }

    /// `single_max_width`: 260, 480 from sw600dp. The width of the sign-in forms' fields.
    var singleMaxWidth: CGFloat { isSw600 ? 480 : 260 }

    /// `gallery_list_margin_h` and `gallery_grid_margin_h`: 4, 20 from sw600dp, 76 at
    /// sw720dp-land. The side padding of every gallery list and grid.
    var galleryListMarginH: CGFloat { isSw720Land ? 76 : isSw600 ? 20 : 4 }

    /// `gallery_list_interval`: the gap between detail cards, 0 on a phone, 4 from sw600dp.
    var galleryListInterval: CGFloat { isSw600 ? 4 : 0 }

    /// `gallery_search_bar_margin_h`: 6, 20 from sw600dp, 76 at sw720dp-land.
    var gallerySearchBarMarginH: CGFloat { isSw720Land ? 76 : isSw600 ? 20 : 6 }

    /// `search_layout_margin_h`: the search panel's side margin, 4 / 20 / 76.
    var searchLayoutMarginH: CGFloat { isSw720Land ? 76 : isSw600 ? 20 : 4 }

    /// `search_layout_interval`: the gap between the search panel's cards, 0 / 4.
    var searchLayoutInterval: CGFloat { isSw600 ? 4 : 0 }

    /// `drawer_max_width`: the right drawers (EhDrawerLayout), 280 at every width.
    static let drawerMaxWidth: CGFloat = 280

    /// A right drawer over a page `width` wide: `drawer_max_width`, narrowed to leave 24 of
    /// a very narrow page.
    static func rightDrawerWidth(in width: CGFloat) -> CGFloat { min(drawerMaxWidth, max(0, width - 24)) }

    // MARK: AppCompat / Material library dimens

    /// `?attr/actionBarSize` (`abc_action_bar_default_height_material`): 56, 48 in
    /// landscape, 64 from sw600dp (sw600dp outranks land).
    var toolbarHeight: CGFloat { isSw600 ? 64 : isLandscape ? 48 : 56 }

    /// `abc_action_bar_content_inset_material`, which is also
    /// `abc_list_item_padding_horizontal_material`: 16, 24 from sw600dp. A Toolbar title
    /// without a navigation button starts here; list rows (preferences) indent their text by it.
    var toolbarContentInset: CGFloat { isSw600 ? 24 : 16 }

    /// `abc_action_bar_content_inset_with_nav`: a title after the 56-wide navigation button
    /// starts 72 from the edge, 80 from sw600dp.
    var toolbarContentInsetWithNavigation: CGFloat { isSw600 ? 80 : 72 }

    /// `abc_action_button_min_width_material` × the navigation button: 56 wide.
    static let toolbarNavigationWidth: CGFloat = 56

    /// The left navigation drawer: `design_navigation_max_width` (Material NavigationView),
    /// 280, 320 from sw600dp, and DrawerLayout's MIN_DRAWER_MARGIN of 64 to the far edge.
    /// Where the Toolbar's ActionMenuView ends: 4 from the window edge on a phone, 12 from
    /// sw600dp (measured: the overflow dots sit 22 / 30 from the edge, the overflow popup
    /// 4 / 12). Popup menus anchored to the overflow button end there too.
    var toolbarActionsEndInset: CGFloat { isSw600 ? 12 : 4 }
    /// `abc_action_button_min_width_overflow_material`: the overflow button is 36 wide.
    static let toolbarOverflowWidth: CGFloat = 36

    var navigationDrawerWidth: CGFloat { min(isSw600 ? 320 : 280, max(0, width - 64)) }

    /// nav_header_main.xml's height below the status bar. Android draws the 160dp header
    /// from the window top, under its 24dp status bar. An iPad's status bar (24–32) leaves
    /// room for that, so the header ends 160 from the top there; an iPhone's 47–62 inset
    /// would crush the avatar block, so the phone keeps Android's 136 below the bar.
    func navigationHeaderHeight(belowTopInset topInset: CGFloat) -> CGFloat {
        isSw600 ? max(104, 160 - topInset) : 136
    }

    /// `abc_config_prefDialogWidth`: 320, 440 on a large screen, 580 from sw600dp.
    var preferredDialogWidth: CGFloat {
        if isSw600 { return 580 }
        return screenSize >= .large ? 440 : 320
    }

    /// AlertDialog's card width. The window is at least `abc_dialog_min_width_minor` of the
    /// width in portrait (95 %, large 80 %, xlarge 72 %) or `_major` in landscape (65 / 55 /
    /// 45 %), and no narrower than `abc_config_prefDialogWidth`; its background
    /// (`abc_dialog_material_background`) insets the card 16 on each side. Phone 411: 358,
    /// tablet 1280 × 800 either way: 548 (both measured).
    var dialogWidth: CGFloat {
        let fraction: CGFloat
        switch screenSize {
        case .xlarge: fraction = isLandscape ? 0.45 : 0.72
        case .large: fraction = isLandscape ? 0.55 : 0.80
        case .normal: fraction = isLandscape ? 0.65 : 0.95
        }
        let window = min(width, max(preferredDialogWidth, fraction * width))
        return max(0, window - 2 * Self.dialogBackgroundInset)
    }

    /// `abc_dialog_material_background`'s inset around the dialog card.
    static let dialogBackgroundInset: CGFloat = 16

    /// MenuPopupHelper's widest popup: half the window or `abc_config_prefDialogWidth`,
    /// whichever is wider (StandardMenuPopup `mPopupMaxWidth`).
    var popupMenuMaxWidth: CGFloat { min(width - 16, max(width / 2, preferredDialogWidth)) }

    /// ActionBarPolicy.getMaxActionButtons: how many items a Toolbar shows as icons,
    /// the overflow button included.
    var maxToolbarActions: Int {
        if smallestWidth > 600 || width > 600 || (width > 960 && height > 720) || (width > 720 && height > 960) {
            return 5
        }
        if width >= 500 || (width > 640 && height > 480) || (width > 480 && height > 640) { return 4 }
        return width >= 360 ? 3 : 2
    }

    // MARK: Preferences

    /// The settings headers (`BasePreference` rows with an icon): 200 device pixels on both
    /// Android baselines, 76dp at the phone's 2.625 and 100dp at the tablet's 2.0 density.
    var preferenceHeaderHeight: CGFloat { isSw600 ? 100 : 76 }

    /// The settings headers' title: the 56-wide icon frame after the list padding (72 / 80).
    var preferenceHeaderTitleInset: CGFloat { toolbarContentInset + 56 }
}

// MARK: - Environment

private struct EhWindowMetricsKey: EnvironmentKey {
    static let defaultValue = EhWindowMetrics.phone
}

extension EnvironmentValues {
    /// The window's Android metrics, set once at the root by `ehWindowMetricsRoot()`.
    var ehWindowMetrics: EhWindowMetrics {
        get { self[EhWindowMetricsKey.self] }
        set { self[EhWindowMetricsKey.self] = newValue }
    }
}

extension View {
    /// Measures the window this view fills (its size plus its safe-area insets, so the status
    /// bar and the keyboard do not count) and resolves `\.ehWindowMetrics` for everything
    /// inside. Rotation and multitasking resizes re-resolve it live.
    func ehWindowMetricsRoot() -> some View {
        modifier(EhWindowMetricsRoot())
    }
}

private struct EhWindowMetricsRoot: ViewModifier {
    @State private var metrics = EhWindowMetricsRoot.initial

    func body(content: Content) -> some View {
        content
            .environment(\.ehWindowMetrics, metrics)
            .onGeometryChange(for: CGSize.self, of: { proxy in
                let insets = proxy.safeAreaInsets
                return CGSize(width: proxy.size.width + insets.leading + insets.trailing,
                              height: proxy.size.height + insets.top + insets.bottom)
            }) { size in
                let resolved = EhWindowMetrics(size: size)
                if resolved != metrics { metrics = resolved }
            }
    }

    /// The first frame already uses the window's size, so a tablet does not lay out as a phone first.
    private static var initial: EhWindowMetrics {
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds.size }
            .first
        return window.map(EhWindowMetrics.init(size:)) ?? .phone
        #else
        return .phone
        #endif
    }
}
