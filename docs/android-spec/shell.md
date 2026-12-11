# EhViewer Android app shell: UI specification

Source: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7` (EhViewer, versionName 2.0.2.6, classic Java + XML).
Paths below are relative to `app/src/main/` unless shown absolute. Line numbers refer to those files.
Strings are resolved to `values-zh-rCN` first, then `values`. Only zh-CN was resolved.

Key facts:
- One Activity (`MainActivity`) hosts a stack of scenes (`SceneFragment`s) inside a drawer layout.
- Left drawer: material `NavigationView` (drawer width capped at 280dp). Right drawer: scene-supplied `DrawerView`.
- Main list screen: a floating `SearchBar` (CardView) over the content, moved by scroll; a `FabLayout` expandable action menu.
- Only `values-sw600dp` and `values-sw720dp-land` change shell dimensions (SearchBar and SearchLayout margins). Other qualifiers touch preference widgets only. There is no tablet-specific code path in the shell.

---

## 1. Main window and scene stack

### 1.1 Layout tree (`layout/activity_main.xml`)

| Node | Id / class | Lines | Notes |
|---|---|---|---|
| Root | `com.hippo.widget.SafeCoordinatorLayout` | 17 | match_parent |
| Drawer host | `com.hippo.ehviewer.widget.EhDrawerLayout` (`@+id/draw_view`) | 22-26 | `fitsSystemWindows="true"` (26) |
| Content | `com.hippo.ehviewer.widget.EhStageLayout` (`@+id/fragment_container`) | 28-31 | Scenes are added here (`getContainerViewId`, MainActivity.java:212-214) |
| Left drawer | `EhNavigationView` wrapping `NavigationView` (`@+id/nav_view`) | 33-60 | See section 2 |
| Right drawer | `EhDrawerView` (`@+id/right_drawer`) | 95-102 | See section 3 |

`MainActivity` extends `StageActivity`, implements `NavigationView.OnNavigationItemSelectedListener` and `DrawerLayout.DrawerListener` (MainActivity.java:129-130). Drawer and nav view are looked up in `onCreate2` (393-399).

### 1.2 Scene stack and launch modes

Scenes are stacked in `StageActivity` (`scene/StageActivity.java`). Each scene is a `SceneFragment` in the container above. Launch modes are registered statically in `MainActivity` (174-196):

| Scene | Launch mode | Line |
|---|---|---|
| GalleryListScene | SINGLE_TOP | 183 |
| EhTopListScene | SINGLE_TOP | 184 |
| HistoryScene | SINGLE_TOP | 194 |
| SubscriptionsScene, QuickSearchScene, FavoritesScene, DownloadsScene, DownloadLabelsScene | SINGLE_TASK | 185-186, 191-193 |
| SecurityScene, WarningScene, AnalyticsScene, SignInScene, WebViewSignInScene, CookieSignInScene, GetProfileScene, SelectSiteScene | SINGLE_TASK | 175-182 |
| GalleryDetailScene, GalleryInfoScene, GalleryCommentsScene, GalleryPreviewsScene, ProgressScene | STANDARD | 187-190, 195 |

Launch-mode constants are defined in `scene/SceneFragment.java:40-42`. An unregistered scene class throws (`StageActivity.java:248-255`).

Mode semantics (StageActivity.java):
- **STANDARD**: always a new instance pushed on top (`startScene`, 270-399).
- **SINGLE_TOP**: if the top scene is the same class, only `onNewArguments` is called (345-349). Otherwise a new one is pushed.
- **SINGLE_TASK**: if an instance exists anywhere in the stack, all scenes above it are removed and it is re-shown (277-330).

### 1.3 Root scenes vs pushed scenes

- **Root (replaces the whole stack)**: `startSceneFirstly` (StageActivity.java:401-471) removes every scene in the stack except a matching existing instance (not for STANDARD), then pushes the target. Used by the four top drawer items: homepage, subscription, what's hot (all `GalleryListScene`) and top lists (`EhTopListScene`) (MainActivity.java:890-913).
- **Pushed (on top of current stack)**: `startScene`. Used by Favourites, History, Downloads (MainActivity.java:914-922).
- **Separate Activity**: Settings opens `SettingsActivity` for result (923-926). On RESULT_OK the top scene is refreshed (942-947).
- **Startup**: `getLaunchAnnouncer` (218-234) picks a gate scene (Security, Warning, Analytics, SignIn, SelectSite) or `GalleryListScene`. Gate scenes are `SolidScene`s (`processAnnouncer`, 237-267).

### 1.4 Back behavior

1. `MainActivity.onBackPressed` (869-877): if the left or right drawer is open, close drawers. Otherwise call `super`.
2. `StageActivity.onBackPressed` (577-592) forwards to the top `SceneFragment.onBackPressed`.
3. `SceneFragment.onBackPressed` (94-96) calls `finish()`, which calls `StageActivity.finishScene` (64-66, 489-560). That removes the top scene and re-attaches the previous one with scene_close animations.
4. `GalleryListScene.onBackPressed` (1204-1240) handles first: popup, showcase, FAB expanded (collapse), filter-stack pop, then the search state (STATE_SIMPLE_SEARCH/STATE_SEARCH go to STATE_NORMAL), then double-back exit in STATE_NORMAL.
5. Behavior when the last scene is popped: not verified in this pass (StageActivity.java:497-530 not traced).

### 1.5 Per-scene view background

`SceneFragment.onViewCreated` sets the scene view background to `?android:attr/windowBackground` (`scene/SceneFragment.java:104`).

---

## 2. Left drawer (`EhNavigationView` + `NavigationView`)

### 2.1 Geometry

- `EhNavigationView`: `layout_width=wrap_content`, `layout_height=match_parent`, `layout_gravity=left`, `background=?android:attr/windowBackground`, **`maxWidth=@dimen/drawer_max_width` = 280dp** (`activity_main.xml:33-40`; `values/dimens.xml:23`).
- Material `NavigationView` (`nav_view`): wrap_content width, match_parent height, `background=?android:navigationBarColor`, **`paddingBottom=48dip`** (activity_main.xml:50-56), header `@layout/nav_header_main` (58), menu `@menu/nav_drawer_main` (60).
- Bottom overlay (FrameLayout, gravity bottom|center, 63-66) contains a vertical LinearLayout with: `LimitsCountView` (`limits_count_view`, 73-77, `maxHeight=180dp`), then the `change_theme` TextView (79-89, `minWidth=88dip`, `minHeight=48dip`, match_parent width).
- Drawer width is the wrap_content width capped at 280dp. The Material NavigationView's intrinsic width was not verified in this repo.
- Drawer is **never locked open** by the shell code. Default lock mode is unlocked. No screen-size check exists (see section 9.4).

### 2.2 Header (`layout/nav_header_main.xml`)

| Element | Spec | Lines |
|---|---|---|
| Header root | FrameLayout, height **160dp** | 20 |
| Header background | ImageView `@+id/header_background`, match_parent, `centerCrop`, default `@drawable/sadpanda_low_poly` | 23-30 |
| Text/avatar block | LinearLayout, gravity bottom, `marginLeft=32dp`, `marginBottom=16dp` | 32-38 |
| Avatar | `com.hippo.widget.AvatarImageView` `@+id/avatar`, **64dp x 64dp**, `marginBottom=16dp`, circle (`image_circle=true`) | 41-47 |
| Display name | TextView `@+id/display_name`, white (`@android:color/white`), `@dimen/text_small` = **14sp** | 49-55 |

Behavior (MainActivity.java):
- Avatar click opens the avatar-change dialog (397-399, 784-796).
- Background click opens the wallpaper-change dialog (401, 768-779).
- Display name: `Settings.getDisplayName()`, falling back to `R.string.default_display_name` = "Little Hippo" (MainActivity.java:742-749; `values-zh-rCN/strings.xml:55`). `updateProfile` also shows a Toast with the name (747).

### 2.3 Menu (`menu/nav_drawer_main.xml`), in order

Group `checkableBehavior=single` (line 20). Icons are the `v_*_black_x24` vector drawables.

| # | Item id | Label (zh-CN, source) | Icon | Lines | Tap action (MainActivity.java) |
|---|---|---|---|---|---|
| 1 | `nav_homepage` | 主页 (`values-zh-rCN:26`) | `v_homepage_black_x24` | 21-24 | `startSceneFirstly(GalleryListScene, ACTION_HOMEPAGE)` (890-895) |
| 2 | `nav_subscription` | 订阅 (`:27`) | `v_eh_subscription_black_x24` | 26-29 | `startSceneFirstly(GalleryListScene, ACTION_SUBSCRIPTION)` (896-901) |
| 3 | `nav_whats_hot` | 热门 (`:28`) | `v_fire_black_x24` | 31-34 | `startSceneFirstly(GalleryListScene, ACTION_WHATS_HOT)` (902-907) |
| 4 | `nav_top_lists` | 排行榜 (`:29`) | `v_top_lists_x24` | 36-39 | `startSceneFirstly(EhTopListScene, ACTION_TOP_LIST)` (908-913) |
| 5 | `nav_favourite` | 收藏 (`:30`) | `v_heart_black_x24` | 41-44 | `startScene(FavoritesScene)` (914-916) |
| 6 | `nav_history` | 历史 (`:31`) | `v_history_black_x24` | 46-49 | `startScene(HistoryScene)` (917-919) |
| 7 | `nav_downloads` | 下载 (`:32`) | `v_download_black_x24` | 51-54 | `startScene(DownloadsScene)` (920-922) |
| - | (commented `nav_eh_news`) | not shown | - | 56-60 | commented out |
| 8 | `nav_settings` | 设置 (`:34`) | `v_settings_black_x24` | 62-65 | `startActivityForResult(SettingsActivity)` (923-926) |
| - | `nav_stub` | "Stub" (not translated, `values/strings.xml:93`) | none | 67-70 | hidden (`visible=false`), used as "nothing checked" id (MainActivity.java:843-845) |
| - | unnamed stub | "Stub" | none | 71-73 | hidden |

Notes:
- Only the first 8 visible items are reachable. The `nav_stub` case has no `case` in the switch; the default branch throws (MainActivity.java:927-928), but it is hidden.
- After handling (MainActivity.java:931-938): drawers close unless the item is `nav_stub`; `limitsCountView.hide()` runs; returns true.
- Re-selecting the already-checked item is ignored (883-885).
- Checked state is restored in `onResume` via `setNavCheckedItem(mNavCheckedItem)` (623-630, 840-849).

### 2.4 Bottom items

**LimitsCountView** (`widget/LimitsCountView.kt`, layout `layout/limits_count_main.xml`):
- Visible only when `Settings.isLogin()` and `Settings.getShowEhLimits()` (`LimitsCountView.kt:80-84`; `Settings.java:1463-1464`). Otherwise the view is GONE.
- Loads data on drawer open (`MainActivity.onDrawerOpened`, 963-967, `onLoadData(drawerView, true)`), and is hidden on drawer close (970-974) and nav selection (935-937).
- Collapsed bar: `limits_view` FrameLayout, **36dp** high (limits_count_main.xml:100-106), text `limits_count` ("????/????" placeholder), min height 48dp (116-117).
- Expandable rows (hidden until expanded): `from_gallery` (id line 11), `from_torrent` (25), `from_download` (40), `from_hentai` (55), `reset_limits` (85). Each is 24dp high with `limits_home_item_margin_h` / `limits_layout_margin_v` margins. Visibility is animated (`hide()` at `LimitsCountView.kt:215`).

**change_theme** (MainActivity.java:405-435; `activity_main.xml:79-89`):
- Text = current theme label: 亮色主题 / 暗色主题 / 黑色主题 (`values-zh-rCN:22-24`) from `getThemeText` (486-501).
- Full-width, 48dp min height, centered.
- Colors by `Settings.getTheme()`: light (0) → text `theme_change_light` (= colorAccent #e040fb), background white; dark (1) → text `theme_change_other` (= colorPrimary #009688), background grey_850 #323232; black (2) → text colorPrimary, background black. (Settings.java:376-378; colors.xml:32-33; background white / grey_850 / black from MainActivity.java:422, 425, 428)
- Tap: cycles light → dark → black → light (`getNextTheme`, 503-513), then `EhApplication.recreate()` (432-435).

### 2.5 Drawer listener and lock

- `setDrawerListener(this)` (MainActivity.java:394).
- `onDrawerSlide` is empty (957-960). `onDrawerStateChanged` is empty (976-979).
- Left drawer lock is changed only by scenes via `setDrawerLockMode`. `GalleryListScene` locks it when a search state or an expanded FAB is active (1545-1559, 1863-1869). `DownloadsScene` does the same (850-855).

---

## 3. Right drawer (`EhDrawerView`)

- Element: `com.hippo.ehviewer.widget.EhDrawerView` (`@+id/right_drawer`), `layout_gravity=right`, `background=?android:attr/windowBackground`, `clickable=true`, **`maxWidth=280dp`** (activity_main.xml:95-102). Base class: `com.hippo.widget.DrawerView` (`DEFAULT_MAX_WIDTH = 280`, `widget/DrawerView.java:28`).
- `EhDrawerView` returns window top/bottom insets as additional margins (`EhDrawerView.java:42-55`).
- **Supply**: each scene overrides `BaseScene.onCreateDrawerView(inflater, container, savedInstanceState)`. The default returns null (`ehviewer/ui/scene/BaseScene.java:183-186`). `BaseScene.createDrawerView` (166-181) caches the view and restores saved hierarchy state; `destroyDrawerView` (188-197) saves it.
- **Attach / lock**: `MainActivity.onSceneViewCreated` (698-713) clears `right_drawer`, adds the returned view, and sets `LOCK_MODE_UNLOCKED` (right). If null, it sets `LOCK_MODE_LOCKED_CLOSED` (right) (701-711). `onSceneViewDestroyed` calls `destroyDrawerView` (716-723).
- **Scenes using it**:
  - `GalleryListScene`: `drawer_list.xml` with a pager of bookmarks and subscriptions (GalleryListScene.java:1065-1068).
  - `FavoritesScene` (Kotlin): `drawer_list_rv.xml`, with its own `toolbar` titled `R.string.collections` = 收藏夹 (`values-zh-rCN/strings.xml:788`; FavoritesScene.kt:454-461).
  - `DownloadsScene`: `DownloadLabelDraw` (DownloadsScene.java:730-736).
  - `HistoryScene`, `GalleryDetailScene` and other scenes: no `onCreateDrawerView` override (grep).
- **Lock rules inside scenes**:
  - `GalleryListScene.onExpand` (1550-1557): expanded FAB locks both drawers; collapsed unlocks.
  - `GalleryListScene.onStateChange` (1863-1869): NORMAL and SIMPLE_SEARCH unlock both drawers, other states lock both.
  - `onStartDragHandler` locks right (1820-1823). `onEndDragHandler` unlocks right and re-runs `returnSearchBarPosition` (1825-1834).
- Explicit open/toggle API: `MainActivity.openDrawer` / `toggleDrawer` (804-824), exposed via `BaseScene.openDrawer` / `toggleDrawer` (BaseScene.java:97-115). GalleryListScene uses `toggleDrawer(Gravity.LEFT)` for the left icon (1754). A caller for right-side open was not found in the scenes checked.

---

## 4. SearchBar (`widget/SearchBar.java` + `layout/widget_search_bar.xml`)

### 4.1 Placement and style (`layout/scene_gallery_list.xml`)

- Z-order in `FrameLayout @+id/main_layout`: ContentLayout (25-28), SearchLayout (30-33), **SearchBar (35-42)**, FabLayouts (44-109). SearchBar is above content and SearchLayout.
- SearchBar: `layout_width=match_parent`, `layout_height=wrap_content` (line 38).
- Margins: `layout_marginLeft` and `layout_marginRight` = `@dimen/gallery_search_bar_margin_h`; `layout_marginTop` = `@dimen/gallery_search_bar_margin_v` (39-41). **No bottom margin.**
- Style: `style="@style/CardView.Normal"` (line 42).
- Dimension values:

| Qualifier | `gallery_search_bar_margin_h` | `gallery_search_bar_margin_v` | Source |
|---|---|---|---|
| default | **6dp** | **8dp** | `values/dimens.xml:60, 62` |
| `values-sw600dp` (smallest width >= 600dp) | **20dp** | 8dp (inherited) | `values-sw600dp/dimens.xml:31` |
| `values-sw720dp-land` (smallest width >= 720dp and landscape) | **76dp** | 8dp (inherited) | `values-sw720dp-land/dimens.xml:26` |

- `values-sw720dp/dimens.xml` exists but contains no items (lines 17-19). Portrait at >= 720dp therefore uses the sw600dp values.
- `CardView.Normal` (`values/styles.xml:212-220`): `cardCornerRadius=2dp` (213), `cardUseCompatPadding=true` (214), `cardElevation=2dp` (215), `cardMaxElevation=2dp` (216), `cardPreventCornerOverlap=true` (217), `cardBackgroundColor=?attr/contentColorPrimary` (218), `contentPadding=0dp` (219). The compat padding inset that CardView adds is defined by androidx.cardview, not this repo; not resolved.

### 4.2 Layout of the bar (`layout/widget_search_bar.xml`)

Outer structure: vertical LinearLayout (line 20). The top row is a FrameLayout of **height 48dp** (line 27). Its children:

| Child | Id | Position and size | Text / icon | Lines |
|---|---|---|---|---|
| Left icon | `search_menu` ImageView | left|center_vertical, 48dp x 48dp, padding 12dp | icon set in code (section 4.4) | 29-34 |
| Title | `search_title` TextView | center_vertical, width match, margins 48dp left and right | size `text_little_large` = **20sp** (`values/dimens.xml:32`); color `?android:attr/textColorSecondary`; single line | 36-46 |
| Right icon | `search_action` ImageView | right|center_vertical, 48dp x 48dp, padding 12dp | AddDeleteDrawable (section 4.4) | 48-53 |
| Edit text | `search_edit_text` (SearchEditText) | center_vertical, margins 48dp left and right; `visibility=gone` initially | size `text_little_small` = **16sp** (`dimens.xml:34`); `background=@null`; single line; `imeOptions=actionSearch`; `inputType=text` | 55-68 |

- Title and edit text swap via `ViewTransition(title, edit)` (SearchBar.java:137). Showing the edit text is the SEARCH states.
- Suggestion area `list_container` (LinearLayout, `visibility=gone`, lines 72-77):
  - A 1dp `list_header` View with color `?attr/dividerColor` (79-83).
  - A `ListView` `search_bar_list`, `wrap_content`, with `dividerColor` and `dividerHeight=1dp` (85-90). **No max height** is set.
  - Each suggestion row: `search_suggestion_item.xml` with 8dp top/bottom padding and list paddings (search_suggestion_item.xml:7-10).
- The file is a `merge`; its content is a vertical LinearLayout with `wrap_content` height (lines 20-23). The collapsed height is the 48dp row (`mBaseHeight` is measured with WRAP_CONTENT, SearchBar.java:146-148).

### 4.3 SearchBar states (`SearchBar.java`)

- States: `STATE_NORMAL=0`, `STATE_SEARCH=1`, `STATE_SEARCH_LIST=2` (SearchBar.java:70-72).
- Click targets (364-372): title → `Helper.onClickTitle`, left icon → `onClickLeftIcon`, right icon → `onClickRightIcon`. Edit text click → `onSearchEditTextClick`; edit-text back → `onSearchEditTextBackPressed` (553-561).
- IME search action (375-383) → `applySearch`, which stores the query and calls `Helper.onApplySearch` (335-349).
- `setState(state, animation)` (394-433):
  - From NORMAL: shows the edit text, focuses it; for SEARCH_LIST shows IME and suggestions.
  - Suggestions expand/collapse with a 300ms `progress` animation (`ANIMATE_TIME`, line 68; 440-502). `draw()` clips the bar to `lerp(baseHeight, height, progress)` (524-536).
- Suggestions are built in `updateSuggestions` (172-236): provider items, then search history (`SearchDatabase`, up to 128), then tag suggestions from `EhTagDatabase` for the last token.

### 4.4 Icons and hint in GalleryListScene

- Left icon: `DrawerArrowDrawable` in color `drawableColorPrimary` (GalleryListScene.java:684). Hamburger at rest (progress 0); morphs to back-arrow on `setArrow` (DrawerArrowDrawable.java:193-202).
- Right icon: `AddDeleteDrawable` in `drawableColorPrimary` (GalleryListScene.java:685). Morphs to `setDelete` when leaving NORMAL (1846-1847), back to `setAdd` on returning to NORMAL (1851-1852, 1857-1858). Initial pose at construction: not verified (`AddDeleteDrawable.java:49`).
- Left icon tap (1748-1758): NORMAL → open left drawer; otherwise → go to STATE_NORMAL.
- Right icon tap (1760-1771): NORMAL → STATE_SEARCH; otherwise → clear the edit text.
- Hint text: "搜索 E-Hentai" / "搜索 ExHentai" (`values-zh-rCN:147-148`), with a magnifier `v_magnify_x24` ImageSpan at the start, 1.25x the edit text size (GalleryListScene.java:468-478).

### 4.5 Scene state machine (GalleryListScene)

`GalleryListScene.setState` (1654-1737) maps its four states to SearchBar states:

| GalleryListScene state | SearchBar state | Trigger |
|---|---|---|
| STATE_NORMAL | STATE_NORMAL | default; back from search |
| STATE_SIMPLE_SEARCH | STATE_SEARCH_LIST | title tap (1740-1744) |
| STATE_SEARCH | STATE_SEARCH | right icon tap in NORMAL (1766) |
| STATE_SEARCH_SHOW_LIST | STATE_SEARCH_LIST | search-list path (1680-1686) |

### 4.6 Hide and show on scroll (exact rule, `widget/SearchBarMover.java`)

Wiring: `new SearchBarMover(this, mSearchBar, mRecyclerView, mSearchLayout)` (GalleryListScene.java:709). The Helper (1899-1920) decides which recycler is "valid" for the current state.

Scroll (`onScrolled`, SearchBarMover.java:61-70):
- `oldBottom = y2(bar)` (bottom edge including translation).
- `step = clamp(-dy, -oldBottom, -translationY)`, then `translationY += step`.
- Result: scrolling content down (dy > 0) moves the bar up, but never past its own bottom edge (fully hidden at y2 = 0). Scrolling up brings it back, but never below translation 0.

Idle (`onScrollStateChanged`, 55-59) and programmatic calls to `returnSearchBarPosition` (77-151) use this decision (83-98):
1. If `forceShowSearchBar()` is true (state SIMPLE_SEARCH or SEARCH_SHOW_LIST, GalleryListScene.java:1918-1920): **show**.
2. Else if the valid recycler is not shown: **show**.
3. Else if `computeVerticalScrollOffset() < bar.getBottom()`: **show**.
4. Else: **show if y2(bar) > bar.height / 2**; otherwise hide.

Animation: 300ms `ValueAnimator` (`ANIMATE_TIME`, line 30). Show → translation to 0. Hide → translation to `-y2` (fully off the top). Same-target calls are ignored while animating (113-117).

`showSearchBar` (157-209) always animates the bar back to 0. GalleryListScene calls it from `onChangeSearchMode` (1872-1877). `returnSearchBarPosition` is also called on every state change (1672-1732) and on drag end (1831).

---

## 5. FabLayout (`widget/FabLayout.java`)

### 5.1 Position and sizes

- `FabLayout` is a ViewGroup that accepts only `FloatingActionButton` children (FabLayout.java:80-86).
- In `scene_gallery_list.xml` it is `match_parent`/`match_parent` with `paddingRight=@dimen/corner_fab_margin` and `paddingBottom=@dimen/corner_fab_margin` (lines 44-50, 91-96). **corner_fab_margin = 16dp** (`values/dimens.xml:121`). `clipToPadding=false` (FabLayout.java:72).
- Size constants (`values/dimens.xml`): `fab_size = 56dp` (line 114), `fab_min_size = 40dp` (115), `fab_layout_primary_margin = 24dp` (112), `fab_layout_secondary_margin = 16dp` (113).
- Layout (`FabLayout.onLayout`, 143-171), bottom-up from the last child:
  - Last child (primary): right-aligned at `width - paddingRight`, bottom at `height - paddingBottom`. Occupies 56dp.
  - Then `bottom -= 56 + 24`.
  - Each other (secondary) child: 40dp high, `bottom -= 40 + 16`, so the spacing between minis is 16dp and the gap from the primary is 24dp.
  - Layout runs from the last child to the first, so child index 0 ends up topmost.

### 5.2 Children in GalleryListScene (`scene_gallery_list.xml`)

First FabLayout (44-89), child order top to bottom (index 0 is topmost):
1. `tag_filter` (mini, filter icon) (52-58)
2. go-to mini (60-65)
3. refresh mini (67-72)
4. random mini, `scaleX=-1` (74-80)
5. primary: regular FAB, `backgroundTint=?attr/widgetColorThemePrimary` (83-87)

Second FabLayout (91-109): `search_fab`, regular FAB with magnifier icon `v_magnify_dark_x24`, initially `invisible`, `scaleX/Y=0` (98-107).

Mini FABs use `Widget.Design.FloatingActionButton.Mini`; mini tint is `widgetColorThemeAccent`. The primary FAB is shown with `AddDeleteDrawable` (GalleryListScene.java:704-705).

### 5.3 Expand and collapse

- Initial state after setup: `setAutoCancel(true)`, `setExpanded(false)`, `setHidePrimaryFab(false)` (GalleryListScene.java:697-699).
- `setExpanded(expanded, animation)` (FabLayout.java:227-273):
  - Secondary children (`setSecondaryFabAnimation`, 323-368): translate from/to the primary centre and fade (alpha 0 → 1 on expand, 300ms, `FAST_SLOW_INTERPOLATOR`). On expand the fade-in starts after a 300ms delay (delay = expanded, line 264). On collapse they start immediately.
  - Primary child: animated by `setPrimaryFabAnimation` (276-321: rotate -45° → 0°, scale 0 → 1) only when `setHidePrimaryFab(true)` (255-257). GalleryListScene sets it to false (line 699), so the primary is not animated by FabLayout there; its rotation and scale are driven by GalleryListScene (`selectActionFab`, 1618-1652).
  - With animation=false (before first layout), visibility toggles immediately (241-253).
- Auto-cancel: when expanded and auto-cancel is on, the FabLayout itself is clickable and collapses on tap (`onClick`, FabLayout.java:370-374; `setAutoCancel`, 201-213).
- Taps on secondary children fire `onClickSecondaryFab` only while expanded (378-379). The primary fires `onClickPrimaryFab` (376-377).
- GalleryListScene reacts to expand changes (`onExpand`, 1543-1559): the primary icon becomes delete (x) when expanded and add (+) when collapsed, and both drawers lock while expanded.

### 5.4 Hide on scroll

The **FabLayout itself does not hide**. The GalleryListScene primary FAB is scaled to 0 on scroll (`hideActionFab`, 1573-1581), and returns on upward scroll (`showActionFab`, 1561-1571):
- Scroll listener (`mOnScrollListener`, GalleryListScene.java:266-279): `dy >= touchSlop` → hide; `dy <= -touchSlop/2` → show. `touchSlop = ViewConfiguration.getScaledTouchSlop()` (640).
- Only applies in STATE_NORMAL (1562, 1574).
- Hiding animates scale to 0 with `SLOW_FAST_INTERPOLATOR`; showing animates scale and rotation back to 1 and 0.

---

## 6. ContentLayout (`widget/ContentLayout`, `layout/widget_content_layout.xml`)

Class `com.hippo.widget.ContentLayout extends FrameLayout` (ContentLayout.java:58), inflating `widget_content_layout.xml`.

| Child | Id | Spec | Lines |
|---|---|---|---|
| Progress | `progress` `com.hippo.widget.ProgressView` | wrap_content, centered | xml 21-26 |
| Tip | `tip` TextView | width **228dp**, centered, `gravity=center_horizontal`, `drawablePadding=8dp`, style `TextAppearance.AppCompat.Medium` | 28-35 |
| Content holder | `content_view` FrameLayout | match_parent | 37-40 |
| Refresh | `refresh_layout` `com.hippo.refreshlayout.RefreshLayout` | match_parent | 42-45 |
| Recycler | `recycler_view` `com.hippo.easyrecyclerview.EasyRecyclerView` | match_parent, `clipToPadding=false` | 47-51 |
| Fast scroller | `fast_scroller` `com.hippo.easyrecyclerview.FastScroller` | **30dp** wide, `layout_gravity=right`, paddings L20 / R4 / T8 / B8 | 55-63 |

- Fast scroller handle colour: `widgetColorThemeAccent` (ContentLayout.java:100-102). Refresh colours are fixed loading-indicator colours (104-115).
- `setFitPaddingTop` (ContentLayout.java:149-154) adds a value to the recycler top padding and sets the refresh progress offset. `setFitPaddingBottom` (156-161) adds to the bottom padding.
- **Top clearance for the search bar in GalleryListScene: not applied through `setFitPaddingTop`.** Nothing in the repo calls it (grep). GalleryListScene instead does the following:
  - `fastScroller` top padding += `gallery_padding_top_search_bar` = **64dp** (`values/dimens.xml:64`; GalleryListScene.java:657, 679-680).
  - `refreshLayout.setHeaderTranslationY(64dp)` (682).
  - `mSearchLayout` top padding += 64dp and bottom padding += `gallery_padding_bottom_fab` = **80dp** (`values/dimens.xml:65`; 694-695).
  - The recycler gets only `clipToPadding=false` (673). No top padding is set on the recycler in GalleryListScene (grep). Effect on list-top clearance: not verified.

---

## 7. Toolbar scene (`layout/scene_toolbar.xml`, `ui/scene/ToolbarScene.java`)

`ToolbarScene` (ToolbarScene.java:34) extends `BaseScene`. Its `onCreateView2` is final. It inflates `scene_toolbar` and hosts a subclass view in `content_panel` (47-63). Title, menu and navigation are set in the subclass.

`layout/scene_toolbar.xml` (default):
- Toolbar: `androidx.appcompat.widget.Toolbar` `@+id/toolbar`, **height `?attr/actionBarSize`** (27), width match_parent, `background=?attr/toolbarColor` (29), `theme=ThemeOverlay.AppCompat.Dark.ActionBar` (30), `popupTheme=?attr/toolbarPopupTheme` (31).
- `content_panel` FrameLayout, height 0dp weight 1 (33-37).
- A shadow View 8dp high with `@drawable/shadow_bottom` below the content (39-42).

`layout-v21/scene_toolbar.xml` (API 21+ actually used): same toolbar but **`android:elevation=8dp`** (line 30) and **no shadow View** (no shadow child at lines 34-38).

Base API (ToolbarScene.java):
- Title: `setTitle(int|CharSequence)` (122-132). Applied to the toolbar, or deferred until view creation.
- Menu: `getMenuResId()` (96-98). If non-zero, `inflateMenu`, `onMenuCreated`, `onMenuItemClick` (80-85, 100-105).
- Navigation: `setNavigationIcon(resId|Drawable)` (110-120). Click → `onNavigationClick` (86, 107-109). No default icon.
- Toolbar background click → `onClickListener` (87, 91-93).

Scenes that extend `ToolbarScene` (plain toolbar, no SearchBar unless noted):
- GalleryInfoScene (`GalleryInfoScene.java:49`), GalleryCommentsScene (102), GalleryPreviewsScene (68). Back arrow `v_arrow_left_dark_x24` on GalleryInfoScene (188).
- HistoryScene (`history/HistoryScene.java:80`): title `R.string.history`, back arrow `v_arrow_left_dark_x24` (164-165).
- SubscriptionsScene (`SubscriptionsScene.java:60`): title `R.string.tag_title`, back arrow (144-145).
- QuickSearchScene (`QuickSearchScene.java:52`): title `R.string.quick_search`, back arrow (130-131).
- DownloadLabelsScene (`DownloadLabelsScene.java:53`).
- DownloadsScene (`DownloadsScene.java:113`): **also** hosts a SearchBar through `DownloadSearchController` (DownloadsScene.java:118; `download/part/DownloadSearchController.java:105-117`).

Scenes that do **not** use `scene_toolbar`: GalleryListScene (BaseScene + `scene_gallery_list.xml`), FavoritesScene (BaseScene + SearchBar), and the SolidScenes (login, warning, etc.).

Toolbar height in the default layout: `?attr/actionBarSize` (platform default; not resolved in this repo).

---

## 8. Resource qualifiers (all folders under `app/src/main/res`)

Qualifiers that exist:

| Folder | Kind | Effect on shell |
|---|---|---|
| `values-sw600dp/` | smallest width >= 600dp | Changes `keyline_margin` 16dp → **24dp** (line 20), `single_max_width` 260dp → 480dp (21), `gallery_search_bar_margin_h` 6dp → **20dp** (31), `search_layout_margin_h` 4dp → **20dp** (36), gallery list/grid margins, `search_layout_interval` → 4dp (34). Affects SearchBar and SearchLayout. |
| `values-sw720dp/` | smallest width >= 720dp | `dimens.xml` has no items. No shell effect beyond sw600dp. |
| `values-sw720dp-land/` | smallest width >= 720dp, landscape | `gallery_search_bar_margin_h` = **76dp** (26), `search_layout_margin_h` = **76dp** (29), `gallery_list_margin_h`, `gallery_grid_margin_h` = 76dp (21, 23). |
| `values-sw720dp-w1280dp/` | smallest width >= 720dp and available width >= 1280dp | `preference_widget_width` = 64dp (21). Settings only. |
| `values-land/` | landscape | `preference_widget_width` = 72dp (21). Settings only. No shell effect. |
| `values-large/` | legacy "large" screen-size bucket | `preference_widget_width` = 56dp (21). Settings only. |
| `values-night/` | system night mode | `themes.xml` only defines `ThemeOverlay.Ehviewer.FullscreenContainer`. No shell effect. App theme is chosen by in-app setting, not system night. |
| `values-v19/` | API 19+ | `windowTranslucentStatus=true` for the AppTheme variants (themes.xml:21, 27, 33). |
| `values-v21/` | API 21+ | Transparent status bar and window-drawn system bars for `*.NoActionBar.Translucent` (see section 9). |
| `layout-land/` | landscape | Only `activity_set_security.xml`. No shell layout. |
| `layout-v21/` | API 21+ | `scene_toolbar.xml` (elevation 8dp), `drawer_list.xml`, `drawer_list_rv.xml`, `preference_widget_seekbar.xml`. |
| `values-zh-rCN/`, `zh-rHK/`, `zh-rTW/`, `en/`, `de/`, `es/`, `fr/`, `ja/`, `ko/`, `th/` | language | Strings only. zh-CN is used for this spec. |
| `drawable-*`, `mipmap-*`, `anim/`, `transition*/`, `xml*/`, `color/` | density / API / misc | No shell-level layout qualifiers. |

`layout-sw600dp`, `layout-sw720dp`, `layout-w600dp` and similar layout folders: **not found**.

Tablet/screen code paths: a global search of `app/src/main/java` for `isTablet`, `smallestScreenWidthDp`, `SCREENLAYOUT_SIZE`, `screenWidthDp`, `sw600` returned no matches. **Not found**: no code-level tablet check in the shell.

Manifest (`AndroidManifest.xml:81-86`): MainActivity uses `launchMode=singleTask`, `configChanges=screenSize|uiMode` (so rotation does not recreate it), `theme=@style/AppTheme.Main`, `windowSoftInputMode=stateHidden`. There is no `screenOrientation` on MainActivity, so it rotates freely.

---

## 9. Insets, status bar and theme colors

### 9.1 Insets

- Root of the drawer host has `fitsSystemWindows="true"` (activity_main.xml:26).
- `EhNavigationView` records window top/bottom insets in `onGetWindowPadding` (EhNavigationView.java:71-74). It draws a 0x44000000 scrim over the status-bar area on API 21+ (30-31, 61-67). It returns the bottom inset as an additional bottom margin (82-84).
- `EhDrawerView` returns window top inset as additional top margin (EhDrawerView.java:49-51) and bottom inset (53-55).
- `EhStageLayout` (`ehviewer/widget/EhStageLayout.java:43-55`) also stores insets for its children.
- `EhNavigationView` `NavigationView` has `paddingBottom=48dip` (activity_main.xml:56) to clear the bottom inset.

### 9.2 Status bar

- Theme for MainActivity = `AppTheme.Main` (values/themes.xml:220) → `AppTheme.NoActionBar.Translucent` (values/themes.xml:82-84, `values-v21/themes.xml:32-35`). On API 21+: `windowDrawsSystemBarBackgrounds=true`, `statusBarColor=transparent`. Dark and black variants at values-v21/themes.xml:38-39 and 43-44.
- `MainActivity.onCreate2` calls `mDrawerLayout.setStatusBarColor(colorPrimaryDark)` (MainActivity.java:409). Light → teal_700 #00796b (colors.xml:130). Dark → grey_900 #212121 (values/themes.xml:91; colors.xml:94). Black → #000000 (themes.xml:157). How `com.hippo.drawerlayout.DrawerLayout` paints it was not inspected.
- Light/dark mode of system bars: `windowLightNavigationBar` = true in light (themes.xml:27), false in dark/black (99, 165).
- Navigation bar colour: light white (themes.xml:25); dark grey_850 (97); black #000000 (163).

### 9.3 Theme colors used by the shell

Resolved `?attr/...` values. Light = `BaseTheme` (values/themes.xml:21-70); Dark = `BaseTheme.Dark` (89-141); Black = `BaseTheme.Black` (155-~190). Hex values from `values/colors.xml`.

| Attr | Used by | Light | Dark | Black |
|---|---|---|---|---|
| `android:windowBackground` | drawers, scenes | white #ffffff (themes:30) | grey_850 #323232 (102) | #000000 (168) |
| `toolbarColor` | Toolbar background | colorPrimary teal_500 #009688 (themes:36; colors:78) | `?android:attr/colorBackground` = grey_850 #323232 (108) | #000000 (174) |
| `contentColorPrimary` | SearchBar card background (CardView.Normal), content | grey_100 #f5f5f5 (themes:43; colors:45, 126) | grey_825 #3a3a3a (114; colors:46, 97) | grey_925 #191919 (180; colors:47, 93) |
| `drawableColorPrimary` | SearchBar icons (hamburger, magnifier, +/x) | #8a000000 (themes:40; colors:25) | #ffffffff (111; colors:27) | #ccffffff (177; colors:29) |
| `dividerColor` | suggestion list, list header | #20000000 (themes:35; colors:172) | #20ffffff (107; colors:173) | divider_dark #20ffffff (173) |
| `widgetColorThemePrimary` | primary FAB tint | colorPrimary #009688 (themes:47) | widget_dark grey_700 #616161 (118; colors:54, 102) | widget_black grey_850 #323232 (184; colors:55) |
| `widgetColorThemeAccent` | mini FAB tint, fast scroller handle | colorAccent purple_a200 #e040fb (themes:48; colors:81, 131) | widget_dark grey_700 #616161 (119) | widget_black grey_850 (185) |
| `colorPrimaryDark` | status bar (setStatusBarColor) | teal_700 #00796b (colors:130) | grey_900 #212121 (91) | #000000 (157) |
| `textColorSecondary` (search title) | SearchBar title | `?android:attr/textColorSecondary` (platform, resolved by MaterialComponents parent) | same | same |

Other shell colours:
- Nav header text: `@android:color/white` (nav_header_main.xml:54).
- Nav view and bar background: `?android:navigationBarColor` (see 9.2).
- change_theme colours: section 2.4.

### 9.4 Not found

- Left drawer locked open on large screens: 未找到.
- Tablet-only layouts or behaviours in shell code: 未找到.
- `layout-sw600dp` / `layout-sw720dp` folders: 未找到.
- Recycler top padding for search-bar clearance in GalleryListScene: 未找到 (only `fastScroller`, `refreshLayout` header and `SearchLayout` get the 64dp offset).
- The `AppTheme.Main` style as a resource name: referenced as `R.style.AppTheme_Main` in MainActivity.java:203-207, defined in res as `AppTheme.Main` (values/themes.xml:220-224).
