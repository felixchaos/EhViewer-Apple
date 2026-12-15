#if os(iOS)
import SwiftUI

/// What a page's single header needs from the scene stack.
///
/// The shell draws no header rows of its own (docs/ios-shell-architecture.md, rule 4).
/// Each page puts `EhSceneNavigationButton` at the leading edge of its one header,
/// like Android's `DrawerArrowDrawable` in the SearchBar or Toolbar.
///
/// It stays the same for the layer's lifetime: whether the layer is pushed never changes, and the
/// actions are one long-lived object compared by identity. What does change, whether Back has
/// something to do, is `ehSceneCanGoBack`, read only by the header's buttons.
struct EhSceneChrome: Equatable {
    /// The layer sits above another layer, so its header shows a back arrow.
    var isPushed: Bool
    let actions: any EhSceneChromeActions

    func goBack() { actions.goBack() }
    func openDrawer() { actions.openDrawer() }

    static func == (lhs: EhSceneChrome, rhs: EhSceneChrome) -> Bool {
        lhs.isPushed == rhs.isPushed && lhs.actions === rhs.actions
    }
}

/// Back and the drawer of the scene a page is in: the layer's `WorkspaceSceneActions` in the
/// shell, the activity's own Back in a Toolbar activity.
@MainActor
protocol EhSceneChromeActions: AnyObject {
    func goBack()
    func openDrawer()
}

extension WorkspaceSceneActions: EhSceneChromeActions {}

private struct EhSceneChromeKey: EnvironmentKey {
    static let defaultValue: EhSceneChrome? = nil
}

private struct EhSceneCanGoBackKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var ehSceneChrome: EhSceneChrome? {
        get { self[EhSceneChromeKey.self] }
        set { self[EhSceneChromeKey.self] = newValue }
    }

    /// Back has something to do now: pop the layer, or a page-local back such as leaving
    /// batch selection. The shell decides this; pages never disable Back themselves.
    var ehSceneCanGoBack: Bool {
        get { self[EhSceneCanGoBackKey.self] }
        set { self[EhSceneCanGoBackKey.self] = newValue }
    }
}

/// Leading buttons of a page's one header.
///
/// Android search-bar scenes always show the drawer button and go back with the system Back key
/// (shell.md §4.4). iOS has no Back key, so a layer that can go back adds a back arrow before the
/// drawer button. Both sit in the same row; the shell adds no row of its own.
///
/// A Toolbar scene (`toolbar`) has Android's one navigation icon instead: ToolbarScene pages
/// (History, Downloads, DownloadLabels, detail's pages) set `v_arrow_left_dark_x24`, which goes
/// back. Only a Toolbar scene at the root, with nothing to go back to, shows the drawer button.
///
/// The same two act by swipe on every scene (`WorkspaceNavigationSession.leadingSwipeAction`): a
/// rightward drag from the leading edge opens the drawer, as DrawerLayout's edge does, wherever the
/// scene leaves it unlocked, pushed or not; a rightward drag begun anywhere else in the scene goes
/// Back, as the back arrow does.
struct EhSceneNavigationButton: View {
    @Environment(\.ehSceneChrome) private var chrome
    @Environment(\.ehSceneCanGoBack) private var canGoBack
    @Environment(\.ehWindowMetrics) private var windowMetrics
    /// Pages disable only the drawer (e.g. during batch selection); Back stays with the shell.
    var drawerDisabled = false
    var toolbar = false

    var body: some View {
        if let chrome {
            HStack(spacing: 0) {
                if chrome.isPushed {
                    iconButton("arrow.left", label: "返回", id: "scene-back", action: chrome.goBack)
                        .disabled(!canGoBack)
                }
                if !(toolbar && chrome.isPushed) {
                    iconButton("line.3.horizontal", label: "打开导航菜单", id: "scene-drawer", action: chrome.openDrawer)
                        .disabled(drawerDisabled)
                }
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                // The Toolbar's navigation icon is `v_arrow_left_dark_x24` (shared with the
                // settings action bar).
                if toolbar && symbol == "arrow.left" {
                    EhDrawableIcon("v_arrow_left_dark_x24")
                } else {
                    Image(systemName: symbol).font(.title3)
                }
            }
                // The Toolbar's navigation button is 56dp wide and as tall as the Toolbar.
                .frame(width: toolbar ? EhWindowMetrics.toolbarNavigationWidth : 44,
                       height: toolbar ? windowMetrics.toolbarHeight : 48)
                .contentShape(Rectangle())
        }
        // No colour of its own: the Toolbar draws it white, the SearchBar card
        // in `drawableColorPrimary`.
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}
#endif
