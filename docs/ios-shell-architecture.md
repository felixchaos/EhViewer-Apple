# iOS shell architecture (Android parity)

Target: the navigation model of Android EhViewer (xiaojieonly SXJ 2.0.2.6). Android specs live in
`docs/android-spec/` (shell.md, gallery-list.md, library.md). This document says how the iOS app
maps onto them. macOS keeps its own `NavigationSplitView` shell and is not covered here.

## What was wrong

Before this change one iOS window ran three navigation systems at once:

1. A stack of workspace layers (`WorkspaceNavigationSession.layers`) — this is Android's scene stack.
2. Inside every layer, a full tab app (`MainTabNavigation`: 首页/收藏/下载/历史/我的, a floating
   bottom tab bar on narrow widths, a hamburger-only toolbar row on wide widths).
3. Inside 首页, a second source switcher (`EhTopTabs`: 首页/搜索/订阅/热门/排行, plus toplist pills).

Every switched-away tab and source stayed mounted with `opacity(0)`, and every system drew its own
header row (drawer-visit header, workspace header, tablet toolbar, page header), so pages showed two
or three header rows and hidden lists kept updating in the background.

## Rules

1. **One stack per window.** `WorkspaceNavigationSession.layers` is the scene stack. Each layer shows
   exactly one destination for its whole life. Nothing inside a layer switches tabs or sources.
2. **Launch modes follow Android** (shell.md §1.2-1.3):
   - 首页 / 订阅 / 热门 / 排行榜 from the drawer → `replaceRoot` (startSceneFirstly).
   - 收藏 / 历史 / 下载 → `openDrawerVisit` (startScene; an existing instance is brought back).
   - 设置 → full-screen overlay (Android opens a separate activity).
   - Tag / uploader searches → `push` a new layer.
3. **Only the back stack is retained.** Layers below the top stay mounted (they are the back stack).
   No hidden tabs, no hidden sources.
4. **One header per scene, drawn by the page.** The shell draws no header rows. A page gets its
   leading button from `\.ehSceneChrome`: hamburger (opens the left drawer) at the root of the stack,
   back arrow when the layer can go back.
   - Gallery lists and favorites: Android `SearchBar` card (shell.md §4).
   - Downloads and history: Android toolbar row (shell.md §7).
   - iOS difference: Android search-bar scenes always show the hamburger and rely on the system
     Back key. iOS has no Back key, so on a layer that can go back the leading button is a back
     arrow; the left-edge swipe (`LeadingEdgeBackBridge`) also goes back.
5. **Drawers belong to the shell.** Left drawer = `MainTabView.navigationDrawer` (shell.md §2).
   Right drawer content is supplied by the page (`RightDrawerModifier`), as Android's
   `onCreateDrawerView` (shell.md §3).
6. **No bottom tab bar on iOS.** Android has none.

## Migration phases

1. Shell: rules 1-6 above (this change).
2. Move gallery detail, previews, comments and reader onto the scene stack, and remove the
   per-page `NavigationStack`s.
3. Port each page's layout to its Android spec (search-bar card, FAB cluster, item layouts).
   Page logic moves out of view files into view models as each page is ported.
