#if os(iOS)
import SwiftUI

/// What a page's single header needs from the scene stack.
///
/// The shell draws no header rows of its own (docs/ios-shell-architecture.md, rule 4).
/// Each page puts `EhSceneNavigationButton` at the leading edge of its one header,
/// like Android's `DrawerArrowDrawable` in the SearchBar or Toolbar.
struct EhSceneChrome {
    /// The layer sits above another layer, so its header shows a back arrow.
    var isPushed: Bool
    /// Back has something to do now: pop the layer, or a page-local back such as leaving
    /// batch selection. The shell decides this; pages never disable Back themselves.
    var canGoBack: Bool
    var goBack: () -> Void
    var openDrawer: () -> Void
    /// Tags a pushed tag search is scoped to, shown on the page header's subtitle line.
    var scopeTags: [String] = []
}

private struct EhSceneChromeKey: EnvironmentKey {
    static let defaultValue: EhSceneChrome? = nil
}

extension EnvironmentValues {
    var ehSceneChrome: EhSceneChrome? {
        get { self[EhSceneChromeKey.self] }
        set { self[EhSceneChromeKey.self] = newValue }
    }
}

/// Leading buttons of a page's one header.
///
/// Android search-bar scenes always show the drawer button and go back with the system Back key
/// (shell.md §4.4). iOS has no Back key, so a layer that can go back adds a back arrow before the
/// drawer button. Both sit in the same row; the shell adds no row of its own.
struct EhSceneNavigationButton: View {
    @Environment(\.ehSceneChrome) private var chrome
    /// Pages disable only the drawer (e.g. during batch selection); Back stays with the shell.
    var drawerDisabled = false

    var body: some View {
        if let chrome {
            HStack(spacing: 0) {
                if chrome.isPushed {
                    iconButton("arrow.left", label: "返回", id: "scene-back", action: chrome.goBack)
                        .disabled(!chrome.canGoBack)
                }
                iconButton("line.3.horizontal", label: "打开导航菜单", id: "scene-drawer", action: chrome.openDrawer)
                    .disabled(drawerDisabled)
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 48)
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
