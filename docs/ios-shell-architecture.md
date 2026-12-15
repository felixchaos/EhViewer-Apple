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
   leading buttons from `\.ehSceneChrome` (`EhSceneNavigationButton`): the hamburger (opens the left
   drawer) on every scene, as on Android, and on a pushed scene a back arrow before it.
   - Gallery lists and favorites: Android `SearchBar` card (shell.md §4).
   - Downloads, history and detail's pages: Android toolbar row (shell.md §7), `EhPageHeader`;
     pushed pages use `ehPushedPageHeader(title) { actions }`.
   - Gallery detail: back, hamburger and menu float over the cover.
   - iOS difference: Android relies on the system Back key. iOS has no Back key, so a pushed scene
     shows "← ☰". The two act by swipe too (`WorkspaceNavigationSession.leadingSwipeAction`, one
     window recognizer in `LeadingEdgeBackBridge`): a rightward drag from the leading edge strip
     opens the left drawer wherever the scene leaves it unlocked, pushed or not, as DrawerLayout's
     edge does (where it is locked, the edge goes back); a rightward drag begun anywhere else in
     the scene goes back. Back first undoes
     page-local state (selection, search editing, the comment composer) through
     `ehWorkspaceLocalBack` / `\.ehWorkspaceBackRequest`, as Android's `onBackPressed` does.
5. **Drawers belong to the shell.** Left drawer = `MainTabView.navigationDrawer` (shell.md §2).
   Right drawer content is supplied by the page (`RightDrawerModifier`), as Android's
   `onCreateDrawerView` (shell.md §3).
6. **No bottom tab bar on iOS.** Android has none.
   Covered layers stay mounted and are hidden from VoiceOver (`accessibilityHidden`). XCTest on
   iOS 27 still lists accessibility-hidden SwiftUI elements, so each layer is labelled `scene-top`
   or `scene-covered` and UI tests scope their queries to `XCUIApplication.topScene`.
7. **Pages push scenes, not stack destinations.** In the shell a page opens gallery detail and
   detail's pages (gallery info, previews, comments, related search, cover search, parent gallery,
   pasted links) through `\.ehSceneNavigation`, which pushes an `EhScenePage` as a new layer
   (Android `startScene`). Pages in the shell own no `NavigationStack`:
   - `ehNavigationStackUnlessScene` / `EhPageNavigationStack` keep a page's stack only outside the
     shell (macOS, previews).
   - `ehGalleryDestination(item:)` shows a gallery as a scene in the shell and as a stack push
     elsewhere; `ehStackDestination(item:)` registers a stack push only outside the shell.
   - Rows open by tap (`ehOpenOnTap`) instead of hidden `NavigationLink`s.
   One navigation system per window: back, the drawer and the rightward swipe all act on the same
   stack, with no page-owned stack that the shell cannot see.
   The reader stays a full-screen cover (Android opens it as a separate activity). Settings pages and
   the signed-in account hub (`ProfileHomeView`) still push inside their own stacks; they move with
   phase 3, when Settings is ported to Android's layout.
8. **A sheet is its own surface.** A sheet with its own `NavigationStack` (advanced search) applies
   `ehSheetSurface()`, which clears the scene environment: what it pushes stays in the sheet, on its
   stack, instead of opening scenes behind it. While a shell-wide surface (download editor, direct
   reader) covers the stack, no layer is `scene-top`.
9. **Geometry is final only once the stack settles.** Push and pop slide layers; the shell sets
   `ehSceneIsSettled` to false until every slide, removals included, ends. UIKit attachments that
   find their target by on-screen geometry (the fast scroller) attach only when settled. Attached
   mid-slide, the scroller missed the list and never came back after Back.

### Testing the stack

XCTest on iOS 27 lists accessibility-hidden SwiftUI elements, so covered layers stay queryable.
UI tests scope queries to `app.topScene` (the layer marked `scene-top`) and push through
`app.tapToPushScene(_:)` and pop through `app.popScene()`, which wait for the SwiftUI slide that
XCTest's idle wait does not cover. Helpers live in
`ehviewer appleUITests/DrawerNavigationUITestSupport.swift`. Simulator screen recordings can freeze
mid-slide while the app has moved on; trust screenshots and the accessibility tree instead.

## Migration phases

1. Shell: rules 1-6 above. Done.
2. Gallery detail and its pages onto the scene stack, per-page `NavigationStack`s removed in the
   shell (rule 7). Done.
3. Port each page's layout to its Android spec (search-bar card, FAB cluster, item layouts).
   Page logic moves out of view files into view models as each page is ported.
