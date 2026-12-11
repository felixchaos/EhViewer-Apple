# Gallery list screens: Android UI spec (EhViewer 2.0.2.6 fork)

Scope: GalleryListScene (home, subscription, what's hot, search results, tag/uploader search), the search panel (SearchLayout), gallery list items (list and grid), paging and states, and the top-list screen. Shell pieces (nav drawer, SearchBar internals, FabLayout internals) are in `shell.md` and only referenced here.

Read-only reference: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7`. Nothing was built or run.

## 0. Conventions and aliases

All citations are relative to `app/src/main/` unless shown otherwise. `(file:line)` = line number.

| Alias | File |
|---|---|
| GLS | java/com/hippo/ehviewer/ui/scene/gallery/list/GalleryListScene.java |
| GAN | java/com/hippo/ehviewer/ui/scene/gallery/list/GalleryAdapterNew.java |
| BMD | java/com/hippo/ehviewer/ui/scene/gallery/list/BookmarksDraw.java (right drawer, page 0) |
| SBD | java/com/hippo/ehviewer/ui/scene/gallery/list/SubscriptionDraw.java (right drawer, page 1) |
| SL | java/com/hippo/ehviewer/widget/SearchLayout.java |
| SB | java/com/hippo/ehviewer/widget/SearchBar.java |
| CT | java/com/hippo/ehviewer/widget/CategoryTable.java |
| AST | java/com/hippo/ehviewer/widget/AdvanceSearchTable.java |
| CL | java/com/hippo/widget/ContentLayout.java |
| GICH | java/com/hippo/ehviewer/widget/GalleryInfoContentHelper.java |
| FL | java/com/hippo/widget/FabLayout.java |
| AGL | java/com/hippo/widget/recyclerview/AutoStaggeredGridLayoutManager.java |
| TTN | java/com/hippo/ehviewer/widget/TileThumbNew.java |
| SRV | java/com/hippo/ehviewer/widget/SimpleRatingView.java |
| TRI | java/com/hippo/drawable/TriangleDrawable.java |
| EU | java/com/hippo/ehviewer/client/EhUtils.kt |
| ST | java/com/hippo/ehviewer/Settings.java |
| ETS | java/com/hippo/ehviewer/ui/scene/topList/EhTopListScene.kt |
| ETA | java/com/hippo/ehviewer/ui/scene/topList/EhTopListAdapter.java |
| `res/` | `res/layout`, `res/menu`, `res/values`, `res/values-*` |
| zh:N | `res/values-zh-rCN/strings.xml` line N (Chinese UI text) |
| en:N | `res/values/strings.xml` line N (only for `translatable="false"` strings) |
| dimens | `res/values/dimens.xml` unless a qualifier folder is named |

Naming note: the requested `GalleryTopListScene` does not exist. The top list is `ETS` (`EhTopListScene`), with layout `res/layout/scene_gallery_top_list.xml`.

Unverified items are marked **not found** (未找到) and collected in section G.

---

## A. GalleryListScene

### A.1 Scene layout (`res/layout/scene_gallery_list.xml`)

Root is a FrameLayout `main_layout`, match_parent. Children in z-order (bottom to top):

| # | Element / id | Lines | Role |
|---|---|---|---|
| 1 | `ContentLayout` / `content_layout` | 25-28 | Gallery list or grid, pull-to-refresh, fast scroller |
| 2 | `SearchLayout` / `search_layout` | 30-33 | Search panel; only visible in search states (A.4) |
| 3 | `SearchBar` / `search_bar` | 35-42 | Title, hint, left/right icon. Margins: L/R `gallery_search_bar_margin_h`, top `gallery_search_bar_margin_v` (39-41) |
| 4 | `FabLayout` / `fab_layout` | 44-89 | Four mini FABs plus primary FAB (A.3). Root padding R/B = `corner_fab_margin` 16dp (49-50; dimens:121) |
| 5 | `FabLayout` (no id) | 91-109 | Holds only `search_fab` (A.3) |

Runtime padding and margin values:

| Value | Number | Where |
|---|---|---|
| `gallery_search_bar_margin_h` | 6dp (dimens:60) | sw600dp 20dp (sw600dp/dimens.xml:31); sw720dp-land 76dp (sw720dp-land/dimens.xml:26) |
| `gallery_search_bar_margin_v` | 8dp (dimens:62) | no override |
| `gallery_padding_top_search_bar` | 64dp (dimens:64) | added to list top padding (GLS:657, 679-682; GAN:98, 114-118) and to drawer/refresh header offset (GLS:682) |
| `gallery_padding_bottom_fab` | 80dp (dimens:65) | added to bottom padding of the search panel (GLS:658, 694-695) |
| `fab_layout_primary_margin` | 24dp (dimens:112) | gap between primary FAB and mini stack (FL:75, 161) |

### A.2 Modes: SearchBar title, icons, search text

Title is computed in `getSuitableTitleForUrlBuilder` (GLS:524-555) and applied in `onUpdateUrlBuilder` (GLS:579-627). Because `appName=true` there (GLS:604), the homepage title is the app name, not "主页".

| Mode | Condition (ListUrlBuilder) | SearchBar title | Search text | Nav item checked |
|---|---|---|---|---|
| 首页 Homepage | MODE_NORMAL, category NONE, keyword empty, advance -1, minRating -1, pageFrom/To -1 (GLS:530-536) | `app_name` = **EhViewer** (zh:19) (GLS:537) | empty | `nav_homepage` (GLS:614-617) |
| 订阅 Subscription | MODE_SUBSCRIPTION, same empty conditions (GLS:538-544) | **订阅** (zh:27) (GLS:545) | empty | `nav_subscription` (GLS:618-619) |
| 热门 What's hot | MODE_WHATS_HOT (GLS:546-547); title wins over keyword | **热门** (zh:28) | keyword, if any | `nav_whats_hot` (GLS:620-621) |
| 搜索结果 Search results | MODE_NORMAL with keyword (GLS:548-549) | the keyword text | keyword | none (0) (GLS:622-623) |
| 分类 only | keyword empty, exactly one category bit (GLS:550-551) | `EhUtils.getCategory(int)`, lowercase English, e.g. `doujinshi` (EU:103-111) | empty | none |
| 标签搜索 Tag search | MODE_TAG (GLS:596) | keyword as-is | keyword re-quoted by `wrapTagKeyword` (GLS:596-598, 557-576) | none |
| 上传者搜索 Uploader | MODE_UPLOADER | keyword | keyword, not re-quoted (GLS:596 applies to TAG only) | none |
| 多标签过滤 Multi-tag filter | MODE_FILTER from tag clicks while filter FAB is on (GLS:844-846, 857-869) | keyword (joined filter list) | keyword | none |
| 图片搜索 Image search | MODE_IMAGE_SEARCH; keyword normally empty | falls through to `search` = **搜索** (zh:153) (GLS:605-607) | empty | none |
| 排行榜跳转 Top-list follow | MODE_TOP_LIST, reached from ETS (ETS:211-216) | keyword if set, else **搜索** | keyword | none |
| Fallback | nothing matched | **搜索** (zh:153) (GLS:605-607) | keyword | none |

SearchBar icons and hint:

| Element | Normal state (SearchBar NORMAL) | Search states (SearchBar not NORMAL) |
|---|---|---|
| Left icon | Hamburger (`DrawerArrowDrawable`, GLS:684). Tap opens left drawer (GLS:1748-1754) | Arrow. Tap returns to STATE_NORMAL (GLS:1755-1756) |
| Right icon | Plus (`AddDeleteDrawable`, GLS:685). Tap enters STATE_SEARCH (GLS:1761-1766) | X. Tap clears search text (GLS:1767-1770) |
| Title | Tap enters STATE_SIMPLE_SEARCH (GLS:1740-1744) | n/a |
| Hint | Magnifier icon, size = 1.25 x text size, then text **搜索 E-Hentai** (zh:148) or **搜索 ExHentai** (zh:147), chosen by `Settings.getGallerySite()` (GLS:466-479) | same |

Icon morph is driven by SearchBar transitions (GLS:1838-1861): leaving NORMAL sets arrow and X; returning to NORMAL sets hamburger and plus. The initial drawable state is not set explicitly (GLS:684-685) (not found: explicit default).

Nav drawer checked-item mapping is set in `onUpdateUrlBuilder` (GLS:612-627). Nav drawer content is in `shell.md`.

### A.3 Floating action buttons

Secondary cluster `FabLayout` (`fab_layout`). Child index order is the click position (GLS:1468-1490). The primary FAB is the last child (FL:88-89).

| Pos | id | Icon (drawable) | Tint | Size style | Action | Lines |
|---|---|---|---|---|---|---|
| 0 | `tag_filter` | `ic_baseline_filter_none_24`; changes with count (see below) | `widgetColorThemeAccent` | Mini | Toggle multi-tag filter (`filterOpen`). Turning off clears the filter list | XML 52-58; GLS:1470-1472, 1499-1502 |
| 1 | (none) | `v_go_to_dark_x24` | accent | Mini | Opens go-to dialog if `canGoTo()`. No-op in TOP_LIST mode | XML 60-65; GLS:1473-1478 |
| 2 | (none) | `v_refresh_dark_x24` | accent | Mini | `mHelper.refresh()` | XML 67-72; GLS:1480-1482 |
| 3 | (none) | `v_random_dark_x24`, mirrored (`scaleX=-1`) | accent | Mini | Opens a random item from loaded data (`Math.random`) | XML 74-80; GLS:1483-1489 |
| primary (last) | (none) | `AddDeleteDrawable`: + when collapsed, x when expanded | `widgetColorThemePrimary` (XML 86); drawable tint `primary_drawable_dark` (GLS:704) | regular (XML 87) | Toggles expansion in STATE_NORMAL only (GLS:1378-1383) | XML 83-87 |

Filter icon by count (only when filter is open; GLS:1495-1539): 0 = `ic_baseline_filter_24`, 1-9 = `ic_baseline_filter_1_24`..`_9_24`, 10 or more = `ic_baseline_filter_9_plus_24`. When closed = `ic_baseline_filter_none_24`.

Separate `FabLayout` (XML 91-109):

| id | Icon | Size | Initial | Action |
|---|---|---|---|---|
| `search_fab` | `v_magnify_dark_x24` (XML 102) | regular, not Mini (XML 107) | invisible, scale 0 (XML 104-106) | Calls `SearchBar.applySearch(false)`, i.e. submits the current text (GLS:1370-1375; SB:351-356) |

Mini sizes: `Widget.Design.FloatingActionButton.Mini` sets `fabSize=mini` (styles.xml:194-196). The px size comes from the Material library (**not found** in project; not overridden here).

### A.4 FAB visibility and state

Scene states (GLS:171-174): STATE_NORMAL=0, STATE_SIMPLE_SEARCH=1, STATE_SEARCH=2, STATE_SEARCH_SHOW_LIST=3. Transitions in `setState` (GLS:1658-1735).

| Scene state | SearchBar state | Search panel visible | Primary FAB | search_fab | Mini stack |
|---|---|---|---|---|---|
| NORMAL | NORMAL | no | visible unless scrolled away (below) | hidden | expandable |
| SIMPLE_SEARCH (title tap) | SEARCH_LIST (suggestions over list) | no | hidden (GLS:1608-1609) | shown (GLS:1601-1605) | collapsed |
| SEARCH (right "+") | SEARCH | yes (ViewTransition index 1, GLS:1675) | hidden | shown | collapsed |
| SEARCH_SHOW_LIST (tap input) | SEARCH_LIST | yes | hidden | shown | collapsed |

Scroll behavior (only in STATE_NORMAL, GLS:1561-1581):
- Scroll down by `dy >= touch slop` hides the primary FAB (scale to 0, then invisible). Trigger GLS:272-274.
- Scroll up by `dy <= -slop/2` shows it again (GLS:275-276, 1561-1571).
- Slop = `ViewConfiguration.getScaledTouchSlop()` (GLS:640; device-dependent, not in project).

Collapse: mini stack collapses on outside tap (`setAutoCancel(true)`, GLS:697) and on back when expanded (GLS:1212-1214).

### A.5 Right drawer

Gravity RIGHT. Two-page ViewPager (`res/layout/drawer_list.xml:24-27`; GLS:1065-1085). Page 0 = quick search (书签栏). Page 1 = subscription (订阅).

Each page has its own toolbar: logo, title, and menu `res/menu/drawer_gallery_list.xml`.

| Menu item | Icon | Show | Lines |
|---|---|---|---|
| `action_add` (添加, zh:419) | `v_plus_dark_x24` | always (`showAsAction=always`) | menu:22-26 |
| `action_settings` (设置, zh:34) | `v_settings_dark_x24` | ifRoom | menu:28-32 |

Page 0, quick search (`BMD`):
- Toolbar: logo `ic_baseline_bookmarks_24`, title **书签栏** (zh:215) (BMD:108-110).
- Add: if `Settings.getQuickSearchTip()` (ST:362), show readme dialog: title **读我** (zh:224), message zh:223, button **知道了** (zh:123). Otherwise open the add dialog, title **添加书签** (zh:217) (BMD:114-119; GLS:955-1020). Default name is the title without app name (GLS:997). Blocked for image search (GLS:983-985).
- Settings: opens `QuickSearchScene` (BMD:121-123).
- Row tap: loads that quick search into the URL builder, refreshes, sets STATE_NORMAL, closes drawer (BMD:95-104).
- Row layout `res/layout/item_quick_search.xml`: row height 48dp (lines 39-47), delete icon 48dp with 12dp padding (36-42), label 16sp `text_little_small` (44-55; dimens:34), reorder handle 48dp (57-63), divider 1dp `dividerColor` (67-70). Background `contentColorPrimary` (29).
- Empty tip: **点击“+”来添加书签** (zh:216). List hidden when empty (BMD:127-135).
- Toolbar tap switches to page 1 (BMD:137-139).

Page 1, subscription (`SBD`):
- Toolbar: logo `ic_baseline_subscriptions_24`, title **订阅** (zh:27) (SBD:103-105).
- Add: `addNewTag()` (SBD:109-111). Settings: `seeDetailPage()` (SBD:112-114).
- Content: subscription list in `tag_list_parent`, progress `tag_list_view_progress`, `not_login_text` (`res/layout/subscription_draw.xml:26-57`; SBD:92-95).
- Row: `res/layout/item_subscription.xml`, same geometry as quick search (swipe_handler 25-29; label 16sp at 54; divider 1dp at 67-69).
- Empty tip: **点击“+”来添加书签** (zh:229) (SBD:102).
- Row tap: `onTagClick(name)` (GLS:1115-1117, 828-855).
- Toolbar tap switches to page 0 (SBD:119).

Opening the right drawer: no button in Android code. It opens by edge gesture when unlocked. It is also opened once after the quick-search guide is dismissed, when `Settings.getGuideQuickSearch()` is set (GLS:888, 896-912).

### A.6 Drawer locking

| Condition | Left drawer | Right drawer | Lines |
|---|---|---|---|
| FAB expanded | locked closed | locked closed | GLS:1550-1553 |
| FAB collapsed | unlocked | unlocked | GLS:1554-1557 |
| SearchBar new state 0 (NORMAL) or 1 | unlocked | unlocked | GLS:1863-1865 |
| SearchBar new state 2 (SEARCH_LIST) | locked closed | locked closed | GLS:1866-1868 |
| Dragging tag-list handler in right drawer | n/a | locked during drag | GLS:1820-1834 |

Note: GLS:1863 compares the SearchBar state against scene constants. Scene `STATE_SIMPLE_SEARCH` = 1 equals SearchBar `STATE_SEARCH` = 1 (SB:70-72). So SearchBar SEARCH unlocks the drawers, and only SEARCH_LIST locks them. This is the code as written.

---

## B. Search mode (SearchLayout)

### B.1 Panel structure

`SL` is a RecyclerView with three item types in normal mode and two in image mode (SL:66-78). Each card is `res/layout/search_category.xml` (CardView.Normal, margin 2dp at line 21; title row 48dp at dimens:104; body padding `keyline_margin`, 16dp (dimens:20), 24dp on sw600dp (sw600dp/dimens.xml:20)).

| Card (title, zh) | Content | Lines |
|---|---|---|
| **普通搜索** (zh:175) | category table + mode radios + help + advanced switch (`res/layout/search_normal.xml`) | SL:136-145 |
| **高级选项** (zh:176) | `widget_advance_search_table.xml` (B.3). Only present when switch is on | SL:148-149; SL:382-384 |
| **图片搜索** (zh:177) | image search (`ImageSearchLayout`, not expanded) | SL:152 |
| Action row | left: **图片搜索** (zh:173) or **关键字搜索** (zh:172) toggles mode; right: **标签检索** (zh:178) opens tag selector | `res/layout/search_action.xml:24-59`; SL:156-178 |

Item spacing: `search_layout_interval` 0dp, `search_layout_margin_h` 4dp, `search_layout_margin_v` 4dp (dimens:75, 77, 79). sw600dp: interval 4dp and margin_h 20dp (sw600dp/dimens.xml:34, 36). sw720dp-land margin_h 76dp (sw720dp-land/dimens.xml:29) (SL:127-133).

Normal card, `res/layout/search_normal.xml`:
- Category table (`CT`) at top, bottom margin 8dp (xml:26-30; dimens:101).
- Mode radio group (2 columns, default **一般搜索**) (xml:35-68; SL:266-281):
  - 一般搜索 (zh:179) = MODE_NORMAL
  - 订阅搜索 (zh:180) = MODE_SUBSCRIPTION
  - 指定上传者 (zh:181) = MODE_UPLOADER
  - 指定标签 (zh:182) = MODE_TAG
- Help icon `v_help_circle_x24`, 36dp with 6dp padding (xml:76-81). Opens dialog with **search_tip** (zh:185) (SL:352-358).
- Switch **启用高级选项** (zh:183), toggles the advanced card at position 1 (xml:88-93; SL:244-258).

Category table (`CT`):
- 2 columns, 5 rows: row 0 DOUJINSHI, MANGA; row 1 ARTIST CG, GAME CG; row 2 WESTERN, NON-H; row 3 IMAGE SET, COSPLAY; row 4 ASIAN PORN, MISC (CT:64-82; `res/layout/widget_category_table.xml:20-144`).
- Labels are non-translated English (en:72-82), e.g. `artist_cg` = "ARTIST CG".
- Each cell: `CategoryText` style, subhead bold centered (styles.xml:130-136); min height 40dp (dimens:94); margin 4dp (dimens:95); white text.
- Checked = shown. Unchecked = bit set in category mask = excluded (CT:113-123 and 130-138).
- Long press one cell: selects only it, deselects the rest (CT:94-100).

### B.2 Mode and submit

`formatListUrlBuilder` (SL:261-296):
- Normal: mode from radio; keyword; category mask from `CT`. If advanced switch is on, also advance bits, minRating, pageFrom, pageTo (SL:284-289).
- Image: MODE_IMAGE_SEARCH via `ImageSearchLayout` (SL:291-293).
- Note: advanced options are applied for all normal-mode radios (SL:284-289). The help text says uploader and tag modes ignore them (zh:185). The code does not do that. Follow the code.

When the scene opens the search panel, the radio is preset from the current mode (GLS:589-592): subscription mode selects **订阅搜索**, all others select **一般搜索**. Upload and tag radios are never preset from the builder.

`onApplySearch` (GLS:1781-1811):
- Strips CR and LF (GLS:1787-1789).
- If state is SEARCH or SEARCH_SHOW_LIST: formats the URL builder from the panel (GLS:1791-1797). On `EhException`, shows a toast and stops (GLS:1794-1796).
- If state is SIMPLE_SEARCH (title entry): reset builder, keep SUBSCRIPTION if current, else NORMAL; set keyword only. Category and advanced fields are dropped (GLS:1798-1806).
- Then `onUpdateUrlBuilder`, `mHelper.refresh()`, and back to STATE_NORMAL (GLS:1808-1810).

SearchBar side (SB:335-349): trims input; empty is ignored unless `mAllowEmptySearch`; writes history with `mSearchDatabase.addQuery` (SB:345-346); then calls scene `onApplySearch`.

Tag selector result: selected tags go into the search text and submit immediately (GLS:503-521; also legacy request 1001 at GLS:1939-1948).

### B.3 Advanced options (`res/layout/widget_advance_search_table.xml`)

Labels are zh strings. Checkbox ids are in AST:88-131.

| Row (xml lines) | Controls | Labels (zh line) |
|---|---|---|
| 1 (19-42) | search_gallery, search_gallery_tags | 搜索画廊 (187), 搜索画廊标签 (188) |
| 2 (45-67) | description, torrent filenames | 搜索画廊描述 (189), 搜索种子文件名 (190) |
| 3 (70-92) | only with torrents, low power tags | 仅显示有种子的画廊 (191), 搜索低愿力标签 (192) |
| 4 (95-117) | downvoted tags, expunged | 搜索差评标签 (193), 只显示被删除的画廊 (194) |
| 5 (120-143) | minimum rating checkbox + spinner | 最低评分： (195); spinner entries 2-5 stars (`search_min_rating`, arrays.xml:167-172; zh:234-237) |
| 6 (145-196) | page range from/to | 页数： (196), 到 (197); two EditTexts `spf`, `spt`; suffix string empty (en:284) |
| 7 (199-212) | label | 禁用排除项： (198) |
| 8 (213-244) | disable default filters | 语言 (199), 上传者 (200), 标签 (201) |

Row margins 4dp (dimens:98). Spinner uses `layout_weight=1` (xml:135-142).

### B.4 Suggestions

`SB` shows, in order (SB:181-200):
1. URL suggestions from the scene provider (GLS:481-496). Gallery detail URL opens GalleryDetail by gid and token (GLS:2012-2034). Gallery page URL opens ProgressScene with gid, pToken, page (GLS:2036-2060).
2. Search history, up to 128 matches (SB:188-191; `HistorySuggestion`).
3. Tag completion from `EhTagDatabase` for the last token (SB:193-200; rest not expanded).

Row layout `res/layout/search_suggestion_item.xml` (SB:641). The adapter reads `getText(TextView)` only (SB:651-652).

Finding: the URL rows return `null` from `getText(TextView)` (GLS:2031-2033, 2058-2060). The text "打开画廊" (zh:149) exists only in `UrlSuggestion.getText(float)` (GLS:1980-1992), which the adapter does not call. Per the code, the URL row shows an empty hint and no text. Treat as observed behavior, not a designed one.

Clicking a suggestion collapses the search state: SIMPLE_SEARCH returns to NORMAL, SEARCH_SHOW_LIST returns to SEARCH (GLS:1995-2003).

---

## C. Gallery list items

### C.1 Layout mode and columns

- Setting `list_mode`: 0 = 详情 (list/detail, default), 1 = 缩略图 (grid/thumb). Label 列表模式 (zh:515); values 详情 (zh:516), 缩略图 (zh:517); arrays.xml:60-68; `res/xml/eh_settings.xml:96-101`; default `ST:445-449`.
- Scene reads the mode once when creating the adapter (GLS:667-668). **In-scene toggle not found** (only `setType` call found is in GLS:1882 for an Intent).
- List sub-setting `detail_size`: 0 = 长 (default, 480dp), 1 = 短 (320dp). Labels: 详情大小 (zh:520), 长 (zh:521), 短 (zh:522). Columns: dimens:67-68. Default `ST:452-468`.
- Grid sub-setting `thumb_size`: 0 = 大 (160dp), 1 = 中 (default, 120dp), 2 = 小 (80dp). Labels: 缩略图大小 (zh:523), 大/中/小 (zh:524-526). Columns: dimens:70-72. Default `ST:470-488`.

Column count (AGL:57-70, 86-98):
- List: `STRATEGY_MIN_SIZE` (GAN:133-137). Span = `max(1, floor(T / columnWidth))`, where T = RecyclerView width minus left and right padding (AGL:68-70, 80).
- Grid: `STRATEGY_SUITABLE_SIZE` (GAN:152-155). Span = floor(T / w) or floor(T / w) + 1, whichever gives a cell width closer to w (AGL:57-66).

Spacing:

| Mode | interval | margin_h | margin_v | Lines |
|---|---|---|---|---|
| List | `gallery_list_interval` 0dp (sw600dp 4dp) | `gallery_list_margin_h` 4dp (sw600dp 20dp; sw720dp-land 76dp) | `gallery_list_margin_v` 4dp | dimens:46, 48, 50; GAN:140-147 |
| Grid | `gallery_grid_interval` 0dp | `gallery_grid_margin_h` 4dp (sw600dp 20dp; sw720dp-land 76dp) | `gallery_grid_margin_v` 4dp | dimens:53, 55, 57; GAN:158-166 |

Decorator is `com.hippo.easyrecyclerview.MarginItemDecoration` from `com.github.seven332:easyrecyclerview:0.1.1` (app/build.gradle:147). Source is not in this repo (see G).

### C.2 List item (detail mode): `res/layout/item_gallery_list_new.xml`

Card: `CardView.Reactive` (styles.xml:222-224; background `contentColorReactive`), width match_parent, height wrap, margin 2dp (xml:18-21). Inner RelativeLayout (xml:24-128).

| Element | Size and style | Placement | Lines |
|---|---|---|---|
| Thumb `thumb_new` (FixedThumbNew) | XML 80dp x 120dp, but **overridden at runtime** (see C.4) | left | xml:29-35; GAN:189-194 |
| Title `title` | CardTitle: 16sp (`text_little_small`, dimens:34), `textColorPrimary`, max 2 lines, ellipsize end (styles.xml:45-55) | right of thumb, margins L8 T4 R8 | xml:37-46 |
| Uploader `uploader` | CardMessage: 14sp (`text_small`, dimens:35), `textColorSecondary`, 1 line (styles.xml:98-108) | below title, +2dp top margin, left-aligned with title | xml:48-55 |
| Rating `rating` (SimpleRatingView) | 5 stars, 16dp each (`rating_size`, dimens:40), 1dp gap (`rating_interval`, dimens:41). Width 84dp, height 16dp (SRV:74). Half stars from `ceil(rating*2)` (SRV:100-103) | above category, left-aligned with title, bottom margin 4dp | xml:72-78 |
| Category `category` | CardMessage, 14sp, white, `textAllCaps`, padding 8dp L/R and 2dp T/B; background = category color | left-aligned with title, bottom-aligned with thumb, bottom margin 8dp | xml:57-70 |
| Posted `posted` | CardMessage, 14sp | right edge, margin R6 B4 | xml:80-88 |
| Meta row (LinearLayout, `divider=spacer_x6`, 6dp) | see below | right edge, above posted, margin R6 | xml:90-99 |

Meta row children:
- `downloaded`: 16dp icon `v_download_x16`, gone unless downloaded (xml:101-106; GAN:265).
- `favourited`: 16dp icon `v_heart_x16`, shown when `mShowFavourite` (true here, GLS:2067) and `favoriteSlot` between -1 and 10 (xml:108-113; GAN:264).
- `simple_language`: 14sp, gone if empty (xml:115-119; GAN:257-263).
- `pages`: 14sp, text "NP", gone when pages == 0 or `show_gallery_pages` is off (xml:121-125; GAN:235-237). Default off (`ST:511-512`).
- Read progress: if `show_read_progress` is on (`ST:1514-1519`, default on), an async lookup of start page is posted. It shows "X/NP", or "0/NP" when no progress (GAN:239-253). The line after sets plain "NP" (GAN:254). The order makes the async value win only when it arrives later.

Title text: `EhUtils.getSuitableTitle`. Default shows English title, falls back to Japanese (EU:144-150; `show_jpn_title` default false, `ST:504-505`).

Rating visibility: `show_gallery_rating` default true (`ST:1423-1428`). When off, the view is INVISIBLE, not GONE (GAN:222-224).

Category badge text: `EhUtils.getCategory(int)` returns the lowercase name from the first table entry: misc, doujinshi, manga, artistcg, gamecg, imageset, cosplay, asianporn, non-h, western, unknown (EU:73-83, 103-111). Upper-cased by `textAllCaps`. Note the spelling differs from the search panel labels (en:72-82).

Category colors (ARGB, alpha FF). From EU:35-45:

DOUJINSHI #F44336, MANGA #FF9800, ARTIST CG #FBC02D, GAME CG #4CAF50, WESTERN #8BC34A, NON-H #2196F3, IMAGE SET #3F51B5, COSPLAY #9C27B0, ASIAN PORN #9575CD, MISC #F06292, unknown #000000.

Grid item: `res/layout/item_gallery_grid_new.xml` (18-53):
- Card `CardView.Normal` (styles.xml:212-220: radius 2dp, elevation 2dp, compat padding on), margin 2dp (xml:18-24).
- Thumb `TileThumbNew`, match_parent width, wrap height from aspect, `centerCrop`, foreground `tile_background` (xml:26-33).
- Category triangle: TextView 32dp x 24dp, top-right (xml:35-39). Drawn by `TriangleDrawable` as a right triangle filled with category color (GAN:271-279; TRI:46-50).
- Language: 10dp (not sp), bold, white, top-right, margin R2 (xml:41-51).
- Grid shows no title, uploader, rating, posted, pages, or favourite/downloaded icons (xml; GAN:268-282).

### C.3 Thumb aspect and sizes

- List thumb height = height of `item_gallery_list_thumb_height.xml` measured at 1024 px wide (GAN:104-106). Width = height x 2/3 (GAN:107, 189-194). **Not a fixed 120dp.** Measured layout: title CardTitle `lines=2` marginTop 4dp; uploader CardMessage `lines=1` marginTop 2dp; rating 16dp marginTop 2dp; category CardMessage marginTop 4dp, marginBottom 8dp, padding 2dp T/B and 8dp L/R, `lines=1` (xml:24-56).
- Grid thumb: aspect = image width / height clamped to [0.33, 1.5], default 0.67 when unknown (TTN:27-29, 43-50; GAN:268-270).

### C.4 Interactions

| Gesture | List (detail) | Grid |
|---|---|---|
| Tap row | open detail (GLS:1252-1256, 1256-1275) | same |
| Tap thumb | if no tags: open detail. If tags: toggle popup of tag chips anchored to thumb (GLS:731-772). Failed thumb: retry load (GLS:733-736) | no thumb tap handler (GAN:320-327 only in list type) |
| Tap chip in popup | search that tag (GLS:762-766, 828-855) | n/a |
| Long press | options dialog: 阅读 (zh:242), 下载 (zh:241) or 删除下载 (zh:213), 收藏 (zh:209) or 移除收藏 (zh:210). Delete asks confirmation (GLS:1280-1364; 1348-1351) | same |

Popup layout `res/layout/list_thumb_popupwindow.xml`: ScrollView with ChipGroup, padding L 5dp (xml:18-24). Width = row width minus thumb width; height = thumb height (GLS:758, 770).

---

## D. Paging, loading, empty and error

Paging is in `CL` (ContentHelper, CL:173-420) and `GICH` (GICH:31-109). The scene implements the fetch in GLS:2083-2139.

### D.1 Next page: infinite scroll, not buttons

- Trigger on scroll: if not refreshing, list is almost at bottom, and (endPage < pages or nextPage == -1 or pages == -1), show footer and load next (CL:270-277).
- Footer load: if endPage or pages is -1, fetch by `nextHref` (CL:300-305). If endPage < pages, fetch page endPage (CL:306-318). If endPage == pages, re-fetch the last page (CL:319-324).
- Next-page keep-position scroll offset: 48dp (CL:344).
- Fetch URL: `mUrlBuilder.build()` (GLS:2103) or `build(pageAction, helper)` for relative pages (GLS:2125).
- Missing next-page URL: toast **没找到下一页** (zh:155) (GLS:2126-2131).

### D.2 Pull to refresh

- Header pull: if startPage > 0, load previous page (CL:284-288). Else if `prevHref` exists, load it (CL:289-293). Else full refresh (CL:294-296).
- Refresh layout header offset = 64dp (GLS:682). Indicators are library-provided (**not found** in project).

### D.3 Go to

- Button: FAB position 1 (A.3). Allowed only when content is showing (`canGoTo`, CL:963-965). No-op in TOP_LIST (GLS:1474-1476).
- If `pages < 0` (unknown page count): date-jump dialog (GLS:1392-1393, 1399-1416). If no `nextHref`: toast **当前列表没有更多数据** (zh:156) (GLS:1403-1406). Layout `res/layout/gallery_list_date_jump_dialog.xml` and `gallery_list_jump_selector.xml` (not expanded).
- Otherwise page dialog (GLS:1418-1450):
  - Title **跳页** (zh:344), hint **第 %1$d 页，共 %2$d 页** with current page + 1 and total (zh:231; GLS:1421).
  - Number-only input (GLS:1423).
  - Positive button is the system OK label (android.R.string.ok; not in repo).
  - Parse failure: **非法数字** (zh:99). Out of range: **越界** (zh:90) (GLS:1436-1443).
  - On OK: `mHelper.goTo(page)` (GLS:1446). In-range pages scroll locally (CL:985-991). Previous and next pages load (CL:992-1007). Other pages: CL:1008-1010 and after, not expanded.

### D.4 Empty, loading, error

Container (`res/layout/widget_content_layout.xml`, merged into `CL`):
- Loading: `ProgressView` centered (xml:21-26).
- Tip view `tip`: width 228dp, centered, drawable above with 8dp padding, style `TextAppearance.AppCompat.Medium` (xml:28-35). The Medium size is **not found** in project (library default).
- Tip drawable: `big_sad_pandroid` (CL:353-355).
- Tapping tip retries (CL:363-364).
- Fast scroller: 30dp wide, right side (xml:55-63).

Empty text (GLS:1958-1967):
- Default: **什么都没有找到** (zh:150).
- Subscription mode with no watched tags: **请至 设置->EH->我的标签 订阅标签** (zh:151).
- Server custom error string overrides both (GLS:1963-1965).

Error (CL:816-833):
- If list is showing (index 0): toast with readable exception text. Null exception uses **奇怪的错误** (zh:80).
- If tip is showing: the same text goes to tip view.
- `ExceptionUtils.getReadableString` is **not expanded** here.

---

## E. Top list (EhTopListScene, `res/layout/scene_gallery_top_list.xml`)

Layout structure (xml):

| Element | Attributes | Lines |
|---|---|---|
| Root `main_layout` FrameLayout, match_parent | | 2-6 |
| `ProgressView data_loading_view` | centered, wrap | 8-13 |
| `page_detail_view` FrameLayout | match_parent | 15-18 |
| `Spinner top_list_spinner` | height 50dp (dimens:156), margins 12dp (dimens:158), elevation 3dp (dimens:157), background `toolbarColor`, `spinnerMode=dialog`, center text | 20-31 |
| ScrollView | match_parent, top margin 74dp (dimens:159) | 33-44 |
| `RecyclerView top_list_recycler_view` | match_parent width, wrap height | 38-41 |

- **Toolbar**: no toolbar or SearchBar in this layout (**not found**). The app toolbar belongs to the activity (shell).
- **Tabs**: none. Selection is the spinner (**not found**: tab component).

Spinner choices (`top_list_type`, arrays.xml:25-33), with zh labels:

| Pos | Label | zh line |
|---|---|---|
| 0 | 画廊 排行榜 | zh:853 |
| 1 | 上传 排行榜 | zh:854 |
| 2 | 标签 排行榜 | zh:855 |
| 3 | Hentai@Home 排行榜 | zh:856 |
| 4 | EH订阅 排行榜 | zh:857 |
| 5 | 整理 排行榜 | zh:858 |
| 6 | 等级&#038;审核 排行榜 | zh:859 |

Selection (ETS:77-79, 255-263): selecting position N binds section N of the loaded detail and rebinds the adapter. Initial selection is 0. Loads once on first view (ETS:88-94). Cached on re-create (ETS:95-97).

Sections, four time buckets (ETA:41-83, 85-97). Titles (zh):
- index 0: 昨天 (zh:865), URL `tl=15`
- index 1: 过去一个月 (zh:864), `tl=13`
- index 2: 过去一年 (zh:863), `tl=12`
- index 3 (default): 有史以来 (zh:862), `tl=11`

Each bucket is a `gallery_top_list_table_item` (title + TableLayout) (ETA:35-41):
- Bucket title `list_of_time`: style TopListTitle, 20sp (`text_little_large`, dimens:32), `textColorPrimary` (styles.xml:57-66), margins L/R/B 18dp (dimens:160). Underlined and tappable for gallery lists (ETA:43-46).
- Each item `gallery_top_list_item.xml`: outer padding L/R 24dp (dimens:163), bottom 7dp (dimens:161). Inner TextView `list_item`: style TopListItem, 18sp (`text_medium`, dimens:33), `textColorSecondary` (styles.xml:81-95), padding 12dp L/R and 4dp T/B, margin 8dp (xml:23-33).
- Item background: `GradientDrawable` with random color, alpha 160, corner radius 8 (ETA:50-56; ETS:218-224). `top_list_item_radius` 5dp is declared (dimens:162) but not used here.

Item tap (ETS:226-252):
- If item has gid and token: open GalleryDetail directly.
- Else if item has href: open via clipboard URL announcer.
- Else: open GalleryList with keyword = item value. Searches are `searchType=0` MODE_NORMAL, `1` MODE_UPLOADER.
- Title tap in a gallery bucket: GalleryList with `follow=tl=...` (ETS:211-216; ETA:85-97).

Failure: `request()` throws hard-coded text **请求数据失败请更换IP地址或检查网络设置是否正确~** (ETS:137). The callback `onFailure` does nothing (ETS:194-195): no error view.

Back: double-press to exit, 2 seconds (ETS:108-131; zh:118 **再按一次退出**; ETS:41).

---

## F. Tablet and landscape overrides

| Resource | Override | Applies to | Lines |
|---|---|---|---|
| `values-sw600dp/dimens.xml` | `keyline_margin` 24dp (default 16dp) | search card padding | sw600dp:20; dimens:20 |
| same | `gallery_list_interval` 4dp (default 0dp) | list item gap | sw600dp:24; dimens:46 |
| same | `gallery_list_margin_h` 20dp (default 4dp) | list side padding | sw600dp:26; dimens:48 |
| same | `gallery_grid_margin_h` 20dp (default 4dp) | grid side padding | sw600dp:28; dimens:55 |
| same | `gallery_search_bar_margin_h` 20dp (default 6dp) | search bar side margin | sw600dp:31; dimens:60 |
| same | `search_layout_interval` 4dp (default 0dp) | search cards gap | sw600dp:34; dimens:75 |
| same | `search_layout_margin_h` 20dp (default 4dp) | search cards side padding | sw600dp:36; dimens:77 |
| `values-sw720dp-land/dimens.xml` | `gallery_list_margin_h` 76dp | list side padding, landscape | sw720dp-land:21 |
| same | `gallery_grid_margin_h` 76dp | grid side padding, landscape | sw720dp-land:23 |
| same | `gallery_search_bar_margin_h` 76dp | search bar side margin, landscape | sw720dp-land:26 |
| same | `search_layout_margin_h` 76dp | search cards side padding, landscape | sw720dp-land:29 |

Notes:
- sw600dp covers smallest width 600dp and up. No `values-sw720dp` override exists for these names, so sw720dp portrait uses the sw600dp values.
- Not overridden anywhere: column widths, thumb sizes, `rating_size`, `gallery_list_thumb_*`, `gallery_grid_margin_v`, `gallery_grid_interval`, the padding and FAB margins.
- `res/layout-land/` has no gallery, search, or top-list layout (**not found**). `values-land`, `values-large`, `values-sw720dp`, `values-sw720dp-w1280dp` have no matching overrides.
- Column counts come from view width (AGL:80) and the C.1 widths. No separate tablet grid rule exists.

---

## G. Not found and open items

| Item | Status |
|---|---|
| `GalleryTopListScene` class | Not found. Actual class is `EhTopListScene` (ETS) |
| Material FAB pixel sizes (mini and regular) | Not found in project. Library defaults |
| `TextAppearance.AppCompat.Medium` size, `TextAppearance.AppCompat.Subhead` size | Not found in project. Library defaults |
| `MarginItemDecoration`, RefreshLayout header/footer, `android.R.string.ok` | External library or platform; not in repo (app/build.gradle:147) |
| `ExceptionUtils.getReadableString`, `ImageSearchLayout`, tag completion past SB:193-200 | Not expanded |
| Quick search delete/reorder handlers; date-jump dialog widgets | Layout only (item_quick_search.xml:36-63; gallery_list_date_jump_dialog.xml); handler logic not expanded |
| In-scene list/grid toggle | Not found (only Settings) |
| Initial drawable state for hamburger and plus icons | Not found (default class state; not set in GLS:684-685) |
| Suggestion URL row text | Observed empty (see B.4). Confirm on device before relying on it |
| Search help text vs code for advanced options in uploader and tag modes | Conflict (zh:185 vs SL:284-289). Code is authoritative |
