# Gallery detail screens: Android UI spec (EhViewer 2.0.2.6 fork)

Scope: GalleryDetailScene (detail page), GalleryInfoScene ("画廊信息"), GalleryCommentsScene ("画廊评论") and GalleryPreviewsScene ("画廊预览"). Shell pieces (FabLayout internals, ContentLayout internals, scene stack) are in `shell.md` and only referenced here. List items and list launching are in `gallery-list.md`.

Read-only reference: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7`. Nothing was built or run.

## 0. Conventions and aliases

All citations are relative to `app/src/main/` unless shown otherwise. `(file:line)` = line number. Layout files are cited as `res/layout/<name>.xml:N`.

| Alias | File |
|---|---|
| GDS | java/com/hippo/ehviewer/ui/scene/gallery/detail/GalleryDetailScene.java |
| GUD | java/com/hippo/ehviewer/ui/scene/gallery/detail/GalleryUpdateDialog.java |
| TDC | java/com/hippo/ehviewer/ui/scene/gallery/detail/TorrentDownloadController.java |
| GIS | java/com/hippo/ehviewer/ui/scene/GalleryInfoScene.java |
| GCS | java/com/hippo/ehviewer/ui/scene/GalleryCommentsScene.java |
| GPS | java/com/hippo/ehviewer/ui/scene/GalleryPreviewsScene.java |
| BS | java/com/hippo/ehviewer/ui/scene/BaseScene.java |
| TS | java/com/hippo/ehviewer/ui/scene/ToolbarScene.java |
| GLD | java/com/hippo/ehviewer/ui/scene/gallery/list/GalleryListSceneDialog.kt (tag long-press dialog) |
| CO | java/com/hippo/ehviewer/ui/CommonOperations.java |
| EU | java/com/hippo/ehviewer/client/EhUtils.kt |
| ST | java/com/hippo/ehviewer/Settings.java |
| MA | java/com/hippo/ehviewer/ui/MainActivity.java |
| AWL | java/com/hippo/widget/AutoWrapLayout.java |
| SGAS | java/com/hippo/widget/SimpleGridAutoSpanLayout.java |
| SGL | java/com/hippo/widget/SimpleGridLayout.java |
| RSR | java/com/hippo/drawable/RoundSideRectDrawable.java |
| ADP | java/com/hippo/ehviewer/widget/ArchiverDownloadProgress.kt |
| GRB | java/com/hippo/ehviewer/widget/GalleryRatingBar.java |
| `res/` | `res/layout`, `res/menu`, `res/values`, `res/values-*` |
| zh:N | `res/values-zh-rCN/strings.xml` line N (Chinese UI text) |
| dimens | `res/values/dimens.xml` unless a qualifier folder is named |
| themes | `res/values/themes.xml` |
| colors | `res/values/colors.xml` |

Unverified items are marked **not found** and collected in section F.

Key global facts:
- `keyline_margin` = 16dp (dimens:20); **24dp** at `values-sw600dp` (values-sw600dp/dimens.xml:20). Almost every padding in the detail screens uses it, so it is the only tablet override that touches them.
- Launch modes (MA:187-190): GalleryDetailScene, GalleryInfoScene, GalleryCommentsScene, GalleryPreviewsScene are all `LAUNCH_MODE_STANDARD`. A new instance is always pushed. GalleryListScene is `LAUNCH_MODE_SINGLE_TOP` (MA:183).
- The reader is **not a scene**. It is a separate Activity, `GalleryActivity` (GDS:1488-1491).

---

## A. GalleryDetailScene

### A.1 Entry and arguments

- Class `GalleryDetailScene extends BaseScene` (GDS:151). It is **not** a `ToolbarScene`. **There is no toolbar and no title bar** on this screen (BS:45; layout has none, `res/layout/scene_gallery_detail.xml:18-51`). The teal header block is the top of the page.
- Args (GDS:168-176): `action` = one of `action_gallery_info`, `action_download_gallery_info`, `action_gid_token`; plus `gallery_info` (parcelable), `gid`, `token`, `page`.
- `handleArgs` (GDS:325-357): on `action_gallery_info` and `action_download_gallery_info` the gallery is written to history (`EhDB.putHistoryInfo`) at entry (GDS:335-337, 345-347). On `action_gid_token` nothing is written yet.
- Back: `onBackPressed` (GDS:1791-1805). If the main view is shown and the thumb is visible on screen, finish with a shared-element exit transaction (thumb moves back to the list cell) when the previous scene is Gallery list, Downloads, Favorites or History (GDS:1979-2003). Otherwise a plain finish. Scene transitions on enter are disabled (`TRANSITION_ANIMATION_DISABLED = true`, GDS:181).
- Status bar colour comes from the activity (`colorPrimaryDark`, shell.md section 9.3), not from this scene.

### A.2 Scene layout (`res/layout/scene_gallery_detail.xml`)

Root is `FrameLayout @+id/main`, match_parent (18-22). Children, bottom to top:

| # | Element / id | Size | Lines | Notes |
|---|---|---|---|---|
| 1 | `ScrollView` / `scroll_view` | match / match | 24-29 | `overScrollMode=never`, `scrollbars=none`. Holds `gallery_detail_content` (31) |
| 2 | `ProgressView` / `progress_view` | wrap / wrap, gravity center | 35-40 | Style `ProgressView`: min 48dp x 48dp, colour `?attr/progressColor` (styles.xml:27-33). Whole-page spinner |
| 3 | `TextView` / `tip` | **228dp** / wrap, gravity center | 42-49 | `gravity=center_horizontal`, `drawablePadding=8dp`, style `TextAppearance.AppCompat.Medium`. Error text. Top drawable is `big_sad_pandroid` vector at intrinsic size (GDS:557-560). Tap retries (GDS:1445-1448) |

`gallery_detail_content.xml` (18-63): vertical LinearLayout, then a `FrameLayout` (24-26) holding:
1. `gallery_detail_progress` (28-29): a FrameLayout `progress`, match/match, with a centred `ProgressView` with margin `keyline_margin` (`gallery_detail_progress.xml:18-27`). This is the **below-header spinner**.
2. `LinearLayout below_header` (31-38): vertical, wrap height. `divider=?attr/galleryDetailDivider`, `showDividers=middle`, `dividerPadding=@dimen/keyline_margin`. Children in order: header (40-41), info (43-44), actions (46-47), tags (49-50), comments (52-53), previews (55-56).

Divider drawable: 1dp high rectangle. Colour `divider_light` #20000000 in light (`res/drawable/divider_gallery_detail_light.xml`, colors:172), `divider_dark` #20ffffff in dark and black (`divider_gallery_detail_dark.xml`, colors:173; themes:134, 199). `galleryDetailDivider` light: themes:63. Because `showDividers=middle`, a divider appears between blocks, inset by 16dp on both sides (24dp at sw600). No divider above the header or below the previews.

So the page, top to bottom: **Header (teal block with cover, title, uploader, category, action card) / Info / Actions / Tags / Comments preview / Previews preview.** All in one scroll view. There is no bottom bar, no FAB, no tab bar.

### A.3 Page states (GDS:162-166, 901-948)

State is `mState`. Two `ViewTransition`s: T1 switches `scroll_view` (0) / `progress_view` (1) / `tip` (2). T2 switches `below_header` (0) / `progress` (1) (GDS:524, 661).

| State | When | T1 shows | T2 shows | Citation |
|---|---|---|---|---|
| `STATE_NORMAL` | detail loaded | scroll view | below_header | GDS:915-920 |
| `STATE_REFRESH` | no info yet, request running; also menu Refresh and update download | full-page spinner | unchanged | GDS:921-924 |
| `STATE_REFRESH_HEADER` | opened from a `GalleryInfo` (list tap); detail not cached yet | scroll view (header filled from `GalleryInfo`) | below-header spinner | GDS:925-930, 668-671 |
| `STATE_FAILED` / `STATE_INIT` | request failed, or no gid | tip | unchanged | GDS:931-936 |

- On open: if the detail is in the in-memory cache (`getGalleryDetailCache`), bind it at once and show NORMAL (GDS:664-667, 785-788). Else if a `GalleryInfo` is given, bind the header from it (`bindViewFirst`, GDS:950-967) and show the spinner below the header. Else full-page spinner.
- `bindViewFirst` fills: thumb, title (`EhUtils.getSuitableTitle`), uploader, category text and colour, download button text (GDS:958-966).
- Failure: tip text = `ExceptionUtils.getReadableString(e)` (GDS:1935-1943). If the gallery id is missing: `找不到画廊` (`error_cannot_find_gallery`, zh:240; GDS:676). Tap on the tip retries (GDS:1445-1448).
- Update-request failure falls back to NORMAL (GDS:1945-1948).
- Light theme only: on the first transition INIT/FAILED/REFRESH to NORMAL/REFRESH_HEADER, a 300ms circular reveal plays on the teal `color_bg`. Centre is the cover centre (`x = thumbW/2 + keyline`, `y = thumbH/2 + keyline`), radius to the farthest corner (GDS:870-899, 942-947).
- Resume: `onResume` re-binds the read-progress text (GDS:693-699).

### A.4 Header (`res/layout/gallery_detail_header.xml`)

Root `FrameLayout @+id/header`, match / wrap (17-20). It stacks two layers.

**Layer 1: colour block** (22-39). Vertical LinearLayout, match/match. `View color_bg`: match width, height 0dp weight 1, background `?attr/galleryDetailHeaderBackgroundColor`, **elevation 4dp** (27-33). Under it a `Space` of **24dp** (35-37). Effect: the coloured block ends 24dp above the bottom of the header, so the action card sits half on the colour and half on the page.

| Theme | `galleryDetailHeaderBackgroundColor` | Citation |
|---|---|---|
| Light | `contentColorThemePrimary` = colorPrimary teal #009688 | themes:56, 44; colors:129, 78 |
| Dark | `contentColorThemePrimary` = `contentColorPrimary` = grey_825 #3a3a3a | themes:127, 115; colors:46, 97 |
| Black | `@android:color/black` | themes:193 |

**Layer 2: content** (41-200). Vertical LinearLayout, match / wrap.

(a) `RelativeLayout view_head` (46-123), match / wrap, transparent background:

| Id | Type | Size / position | Attributes | Lines |
|---|---|---|---|---|
| `thumb` | `LoadImageView` | **128dp x 192dp** (dimens:125-126). Align parent start; marginStart 16; marginTop 16; marginBottom 16 | `scaleType=fitCenter` | 53-62 |
| `title` | TextView | wrap/wrap. Align top of thumb; toEndOf thumb; marginLeft 16, marginRight 16 | ellipsize end, **maxLines 5**, colour white, **20sp** (`text_little_large`, dimens:32) | 64-75 |
| `uploader` | TextView | wrap/wrap. Below title; alignStart title; marginTop **8dp**; marginEnd 16 | `selectableItemBackgroundBorderless`, singleLine, ellipsize end, white, **16sp** (`text_little_small`, dimens:34) | 77-89 |
| `category` | TextView | wrap/wrap. Below uploader; alignStart title; marginTop **12dp**; marginEnd 16 | padding L/R 8dp, T/B 2dp; singleLine; ellipsize end; `textAllCaps=true`; `textStyle=bold`. No background. Text colour = category colour (GDS:964, 1025). Text size not set (**not found**, platform default) | 91-106 |
| `other_actions` | ImageView | **48dp x 56dp**. Align parent top and end | `selectableItemBackgroundBorderless`; padding L/R 12dp, T/B 16dp; icon `v_dots_vertical_secondary_dark_x24` (three vertical dots) | 108-121 |

Category colours (EU:35-45, `getCategoryColor` EU:113-128) are the same as in `gallery-list.md` line 317: DOUJINSHI #F44336, MANGA #FF9800, ARTIST CG #FBC02D, GAME CG #4CAF50, WESTERN #8BC34A, NON-H #2196F3, IMAGE SET #3F51B5, COSPLAY #9C27B0, ASIAN PORN #9575CD, MISC #F06292, unknown #000000. Category label text comes from `EhUtils.getCategory(category)` (GDS:963). Note: the category text sits on the teal header with no pill behind it.

Title text: `EhUtils.getSuitableTitle` (EU:144-150). If the "show Japanese title" setting is on, use `titleJpn` (fall back to `title`); else `title` (fall back to `titleJpn`).

(b) Centred vertical LinearLayout (125-198), match / wrap, `gravity=center`. Children:

1. `ArchiverDownloadProgress archiver_download_progress` (131-135): match / wrap, **gone** by default. Shows only while an archive download task exists for this gid (ADP, GDS:1054-1058). Inner layout `res/layout/widget_archiver_progress.xml`: vertical, margin L/R `progress_padding` 18dp (dimens:21; file:6-7). Row: status text weight 1, colour `?android:attr/textColorHighlight`, text `档案下载中 %s` (zh:976); pause/resume `ImageButton` 36dp x 36dp, padding 6dp, icon `v_pause_x24`, content description `暂停` (zh:405). Under it a horizontal `ProgressBar`, match width, marginEnd 16dp.
2. `TextView new_version` (137-148): style `ButtonNewVersion` (styles.xml:160-170: bold, centre, minWidth 88dp, minHeight 0, padding L/R 16dp, T/B 4dp, `TextAppearance.AppCompat.Button`). wrap/wrap, margin L/R 16dp. Text `@string/have_new_version` = `点击查看新的画廊版本` (zh:975). Text colour `?attr/textColorThemePrimary2` (themes:38: #1d87e4 via colors:138; **dark and black themes inherit nothing**, the attr is only set on the light theme, themes:38; dark behaviour **not found**). Background in code: `new_version_style` = solid #E6FFEB3B, corner radius 9dp (`res/drawable/new_version_style.xml`, colors:152; GDS:1005). **Visible only if `gd.newVersions != null`** (GDS:1003-1010). Tap opens `GalleryUpdateDialog.showSelectDialog` (GDS:1475-1479): a single-choice list of newer versions; picking one pushes a new GalleryDetailScene (standard) for that URL (GUD:36-52).
3. `MaterialCardView action_card` (150-196): style `CardView.Normal` (corner **2dp**, elevation 2dp, max elevation 2dp, background `?attr/contentColorPrimary`, content padding 0; styles.xml:212-220), `cardUseCompatPadding=true`, match / wrap, margin L/R 16. Card background: light grey_100 #f5f5f5, dark grey_825 #3a3a3a, black grey_925 #191919 (shell.md 9.3).
   Inside: horizontal LinearLayout (159-162), two equal-weight text buttons with a 1dp divider between:
   - `download` (164-173): style `ButtonInCard` (styles.xml:150-158: bold, centre, minHeight 48dp, minWidth 88dp, padding 8dp, `TextAppearance.AppCompat.Button`). weight 1. Text colour `?attr/textColorThemePrimary` (light teal #009688, themes:37; dark and black `?android:attr/textColorSecondary`, themes:109, 175). Text set from download state (A.4.1).
   - Divider (175-180): 1dp wide, match height, marginTop 8dp, marginBottom 8dp, colour `?attr/dividerColor`.
   - `read` (182-192): same style, weight 1, text `阅读` (`@string/read`, zh:242), colour `?attr/textColorThemeAccent` (light purple #e040fb, themes:39, colors:131; dark and black `textColorSecondary`, themes:110, 176).

#### A.4.1 Download button text (GDS:1824-1855)

| `DownloadInfo` state | zh text | zh line |
|---|---|---|
| `STATE_INVALID` (not in list) and default | 下载 | zh:241 |
| `STATE_NONE` | 未启动 | zh:355 |
| `STATE_WAIT` | 等待中 | zh:356 |
| `STATE_DOWNLOAD` | 下载中 | zh:357 |
| `STATE_FINISH` | 已下载 | zh:358 |
| `STATE_FAILED` | 失败 | zh:359 |

The text follows live download state through `DownloadInfoListener` (GDS:1872-1905).

#### A.4.2 Header interactions

| Target | Tap | Long-press | Citation |
|---|---|---|---|
| `thumb` | Full-screen black dialog (`Theme_Black_NoTitleBar_Fullscreen`) with the cover, `fitCenter`; tap anywhere or back dismisses. Needs a non-empty thumb URL | none | GDS:1449-1450, 1617-1651; `res/layout/dialog_gallery_cover.xml:18-31` |
| `title` | Copy the raw `title` to clipboard, Toast `已复制到剪切板` (zh:296) | none | GDS:1589-1593 |
| `uploader` | Push GalleryListScene with `MODE_UPLOADER`, keyword = uploader (ignored if empty) | AlertDialog "屏蔽上传者“%s”？" (zh:276), OK adds an uploader filter, toast `已添加屏蔽项` (zh:278) | GDS:1456-1464, 1729-1730, 1660-1681 |
| `category` | Push GalleryListScene with only that category set in a fresh `ListUrlBuilder` | none | GDS:1465-1472 |
| `other_actions` | `PopupMenu` (anchor gravity TOP) with two items (A.4.3) | none | GDS:1451-1455, 1331-1359 |
| `download` | `onDownload` (A.4.4) | same as tap | GDS:1473-1474, 1731-1737 |
| `read` | Start `GalleryActivity` (action `ACTION_EH`, extra `gallery_info`) with no page extra, so the reader opens at its saved page | none | GDS:1480-1492 |
| `new_version` | Version picker dialog (see above) | none | GDS:1475-1479 |

Opening the list from uploader, category or tag uses `GalleryListScene.startScene` = `Announcer(GalleryListScene)` with `action_list_url_builder` args (GalleryListScene.java:1922-1931). GalleryListScene is `SINGLE_TOP`, so if a list scene is already the top scene it is reused; from the detail scene the top is the detail, so a **new list scene is pushed on top of the detail**. Back returns to the detail.

#### A.4.3 Popup menu (`res/menu/scene_gallery_detail.xml:18-29`)

Shown from the three-dot button. Two items, no icons:

| Id | zh | zh line | Action |
|---|---|---|---|
| `action_refresh` | 刷新 | zh:262 | If not already refreshing: show full-page spinner (`STATE_REFRESH`) and request the detail again (GDS:1350-1355) |
| `action_open_in_other_app` | 在其他应用中打开 | zh:263 | Open the gallery URL via `UrlOpener.openUrl(activity, url, false)` (external browser) (GDS:1343-1349) |

There is **no** other overflow or toolbar menu on this scene.

#### A.4.4 Download tap (GDS:1760-1773)

- If the gallery is not in the download manager: `CommonOperations.startDownload(activity, info, false)` (CO:136-). It may show a label-pick dialog depending on settings, or add silently with toast `已添加至下载列表` (zh:413; CO:161-164).
- If it is already in the list (any state): AlertDialog title `移除下载项` (zh:370), message `从下载列表移除 %s ？` (zh:371), OK removes the download. So tapping a "已下载" button asks to remove.

### A.5 Info block (`res/layout/gallery_detail_info.xml`)

Root: vertical LinearLayout `@+id/info`, match / match, padding **16dp** (`keyline_margin`) (18-24). Whole block is clickable with ripple (GDS:601-602). Tap pushes **GalleryInfoScene** with arg `gallery_detail` (parcelable) (GDS:1493-1496).

Children:

1. `TableLayout` (26-30): match / wrap, padding L/R 16 (so text inset is 32dp from the screen edge at phone size).
   - Row 1 (32-59):

     | Id | Width | Gravity | Content | Lines |
     |---|---|---|---|---|
     | `language` | 0dp, weight 1 | left | `gd.language` raw text | 33-40, GDS:1028 |
     | `pages` | wrap | center | read progress, see below | 42-48 |
     | `size` | 0dp, weight 1 | right | `gd.size` raw text (for example "12.3 MB") | 50-57, GDS:1036 |

   - Row 2 (61-82), `paddingTop=8dp`:

     | Id | Width | Gravity | Content | Lines |
     |---|---|---|---|---|
     | `favoredTimes` | 0dp, weight 1 | left | `♥ %d` (`favored_times`, zh:247; U+2665) with `gd.favoriteCount` | 64-71, GDS:1043 |
     | `posted` | 0dp, weight 1 | right | `gd.posted` raw string from server | 73-80, GDS:1037 |

   All cells: `singleLine=true`, colour `?android:attr/textColorPrimary`. Text size is not set (**not found**; platform TextView default).
   - `pages` text (GDS:1060-1087): `"<startPage+1>/<pages>P"` when the saved reading start page is > 0, else `"0/<pages>P"`. It is computed on a worker thread from `SpiderQueen.findStartPage` and posted back. The Android plural `page_count` (`%d 页`, zh:244-246) is **commented out** (GDS:1032-1035) and is not used.
2. `TextView` (85-91): wrap / wrap, `layout_gravity=center_horizontal`, marginTop **16dp**, text `查看更多信息` (`more_information`, zh:243), colour `?attr/textColorThemeAccent` (light purple #e040fb; dark and black grey `textColorSecondary`). No id. Not a button; the whole info block is the tap target.

### A.6 Actions block (`res/layout/gallery_detail_actions.xml`)

Root vertical LinearLayout `@+id/actions`, match / match, padding top and bottom **16dp** (18-25). No horizontal padding on the root.

1. `HorizontalScrollView actions_scroll_view` (27-35): wrap / wrap, `layout_gravity=center_horizontal`, padding L/R 16dp, `clipToPadding=false`, no scrollbars. So when the row is narrower than the screen it is centred; when wider it scrolls horizontally. The scene blocks the nav-drawer swipe gesture while the touch is inside this row (GDS:529-555).
2. Inside: horizontal LinearLayout (37-42) with `divider=@drawable/spacer_keyline` and `showDividers=middle`. The divider is a transparent `keyline_margin` x `keyline_margin` shape (`res/drawable/spacer_keyline.xml`), so items are **16dp apart (24dp at sw600)**.
3. Each item is a wrap/wrap `TextView` with `gravity=center_horizontal`, `drawablePadding=8dp`, colour `?android:attr/textColorPrimary`, and an **icon above the text** (top compound drawable at intrinsic size; GDS:825-868). All icons are 48dp vectors (`*_primary_x48`). Text size not set (**not found**, platform default). Items, in order:

| # | Id | Lines | Icon drawable | Text (zh) | zh line | Tap | Long-press |
|---|---|---|---|---|---|---|---|
| 1 | `heart_group` (FrameLayout holding `heart` and `heart_outline`, only one visible) | 44-67 | `v_heart_primary_x48` (filled) / `v_heart_outline_primary_x48` | Favourited: folder name `gd.favoriteName`, or `本地收藏` (zh:778) if local-only. Not favourited: `未收藏` (zh:269). The XML default `已收藏` (zh:268) is always overwritten | 268, 269, 778 | Toggle (A.6.1) | Add with folder picker if not yet favourited (A.6.1) |
| 2 | `rate` | 69-76 | `v_thumb_up_primary_x48` | 评分 | 252 | Rate dialog (A.6.2). Needs login | none |
| 3 | `share` | 78-85 | `v_share_primary_x48` | 分享 | 251 | System share sheet with the gallery detail URL (`AppHelper.share`) | none |
| 4 | `torrent` | 87-93 | `v_utorrent_primary_x48` | 种子 (%d) with `torrentCount` | 250 | Torrent list dialog (title `种子`, zh:267; list from `dialog_torrent_list`) | none |
| 5 | `archiver` | 95-102 | `v_archiver_primary_x48` | 档案 | 961 | Archiver download dialog (`ArchiverDownloadDialog`). Needs login | none |
| 6 | `h_h` | 104-111 | `v_archive_hh_primary_x48` | H@H | 841 | H@H archive list dialog, title `通过 H@H 下载` (zh:837); list of archive options, empty text `没有压缩包` (zh:838). Needs login | none |
| 7 | `similar` | 113-120 | `v_similar_primary_x48` | 相似画廊 | 253 | Similar search (A.6.3) | none |
| 8 | `search_cover` | 122-129 | `v_file_find_primary_x48` | 搜索封面 | 254 | Cover image search (A.6.4) | none |

Login gate for rate, archiver and H@H: if `gd.apiUid < 0`, show tip `请先登录` (zh:53) with `LENGTH_LONG` and stop (GDS:1527-1530, 1542-1545, 1554-1557).

Torrent list dialog: `AlertDialog` with `dialog_torrent_list` (progress / error text / ListView; `dialog_torrent_list.xml`), driven by TDC (TDC:77-88). Details of the torrent rows and downloading notification are **not found** in this pass (see F).

4. `AppCompatRatingBar rating` (134-141): wrap / wrap, marginTop **8dp**, `layout_gravity=center_horizontal`, `isIndicator=true` (read-only), theme `RatingBarTheme` (colorControlNormal and colorControlActivated = yellow_800 #F9A825; themes:268-271, colors:88). Star count and step are platform defaults (5 stars, 0.5 step; **not set in repo**). Value = `gd.rating` (GDS:1040).
5. `TextView rating_text` (143-148): wrap / wrap, centred, colour `textColorPrimary`. Text = `rating_text` format `%1$s (%2$.2f, %3$d)` (zh:248) = [word] (average, count). The word comes from `round(rating*2)`: 0 `…`, 1 `快要窒息了`, 2 `瞎眼`, 3 `糟糕`, 4 `不行`, 5 `一般般`, 6 `还行`, 7 `不错`, 8 `很棒`, 9 `好极了`, 10 `根本把持不住` (zh:282-292; GDS:1267-1316). Example: `不错 (3.50, 1234)`.
6. If the setting "show gallery rating" is off (`Settings.getShowGalleryRating`, default true, ST:1423-1430), the bar and text are **INVISIBLE** (keep their space) (GDS:645-648).

#### A.6.1 Favourite

- Tap (GDS:1497-1515): ignore if a favourite change is in flight (`mModifingFavorites`). If the gallery is local-favourited or `isFavorited`, remove it (local DB row removed, then server request with slot -1; CO:91-100). Else add: if a default slot is saved (`Settings.getDefaultFavSlot()` in -1..9), add straight to it. Otherwise show the folder dialog (CO:63-89).
- Long-press (GDS:1738-1748): only if not yet favourited. Always show the folder dialog (`isDefaultFavSolt=true` skips the default).
- Folder dialog: title `添加收藏` (zh:270); 11 radio items: item 0 `本地收藏` then the 10 server folder names (`Settings.getFavCat`); a check box `记住收藏夹` (zh:271) saves the choice as default (CO:66-87).
- Toasts: `已添加至收藏` (zh:272), `移除收藏` (zh:273); failures `添加收藏失败` (zh:274) and `移除收藏失败` (zh:275) (GDS:2029-2030).

#### A.6.2 Rate dialog (GDS:1550-1565, 2204-2244; `res/layout/dialog_rate.xml:17-41`)

`AlertDialog` title `评分` (zh:252), Cancel / OK. Content: vertical, padding L/R 16dp. Top: text (match width, centred, **16sp**, marginBottom 16dp) showing the rating word. Below: `GalleryRatingBar` (wrap/wrap, centred, theme `RatingBarTheme`, editable). Value 0 is bumped to 0.5 (GRB:63-68). The word updates live as the user drags (GRB:46-52). OK posts the rating. Success toast `评分成功` (zh:264); the stars and text on the page update. Failure `评分失败` (zh:265).

#### A.6.3 Similar gallery (GDS:1374-1401)

Builds a list search in this order, first match wins:
1. Title keyword from `EhUtils.extractTitle(title)`: `MODE_NORMAL`, keyword wrapped in quotes.
2. First `artist:` tag: `MODE_TAG`, keyword `artist:<name>`.
3. Uploader: `MODE_UPLOADER`.

Pushes a GalleryListScene (A.4.2).

#### A.6.4 Search cover (GDS:1403-1435)

Reads the cached cover from disk into a temp file, then pushes GalleryListScene with `MODE_IMAGE_SEARCH`, `useSimilarityScan=true`, `showExpunged=true`. If the cover is not in the disk cache, nothing happens (no message; **no feedback found**).

### A.7 Tags block (`res/layout/gallery_detail_tags.xml`)

Root vertical LinearLayout `@+id/tags`, match / wrap, padding **16dp** (18-24). First child `TextView no_tags` (26-32): wrap/wrap, centred, text `暂无标签` (zh:255), colour `textColorThemeAccent`. Shown only when there are no tag groups; otherwise gone (GDS:1098-1104).

Per tag group (GDS:1110-1148):
- Row = `res/layout/gallery_tag_group.xml:18-24`: horizontal LinearLayout, match / match, padding L/R **16dp**. Rows are stacked vertically with no divider or spacing besides chip margins.
- First child: the **namespace chip** (`item_gallery_tag`): shows the translated namespace name if tag translation is on and a translation exists (`ehTags.getTranslation("n:" + group)`), else the raw English group name (for example `language`, `artist`, `female`). Background = `tagGroupBackgroundColor`.
- Second child: `AutoWrapLayout` (wrap/wrap) holding the **tag chips**. It lays children left to right and wraps to a new line when the next chip does not fit; each line shows at least one chip; alignment is TOP (default) (AWL:109-200). Because it sits after the namespace chip in a horizontal row, the tag area is the remaining width.
- Chip text = translated tag (`ehTags.getTranslation(prefix + tag)`) if translation is on (`Settings.getShowTagTranslations`, default **true**, ST:518-526) and found, else the raw tag. The tag key stored on the view is `<groupName>:<tag>` in English (GDS:1144).

Chip (`res/layout/item_gallery_tag.xml:18-28`): TextView, style `CardMessage` (single line, ellipsize end, maxLines 1; 14sp via `TextAppearance.CardMessage`, styles:98-108), wrap/wrap, **margin 4dp** all sides, **padding L/R 12dp, T/B 4dp**, text colour **white**. Background drawn in code by `RoundSideRectDrawable` (RSR:30-48): a **pill**, fully rounded ends (radius = height / 2), solid colour.

| Theme | Namespace chip `tagGroupBackgroundColor` | Tag chip `tagBackgroundColor` | Citation |
|---|---|---|---|
| Light | colorAccent #e040fb (purple) | colorPrimary #009688 (teal) | themes:53-54; colors:61, 65 |
| Dark | grey_775 #4a4a4a | grey_775 #4a4a4a | themes:124-125; colors:62, 66, 99 |
| Black | grey_875 #292929 | grey_875 #292929 | themes:190-191; colors:63, 67, 95 |

Tag interactions (only tag chips; the namespace chip has none):

| Gesture | Result | Citation |
|---|---|---|
| Tap | Push GalleryListScene, `MODE_TAG`, keyword `<group>:<tag>` (English) | GDS:1595-1601 |
| Long-press | `AlertDialog` (A.7.1) | GDS:1749-1754, 1705-1714 |

#### A.7.1 Tag long-press dialog (GLD:36-81)

- Title: with translation on, `<Chinese name>(<group:tag>)` (`TagTranslationUtil.getTagCN`); else `<group:tag>`.
- List items (`tag_menu_entries`, values/arrays.xml:340-343): `查看定义` (zh:443) opens the wiki definition URL externally; `添加屏蔽项` (zh:442) opens a confirm dialog `屏蔽标签“%s”？` (zh:277), OK adds a tag filter and shows `已添加屏蔽项`.
- Buttons, **not logged in**: negative `复制` (zh:279) copies the tag, toast `标签已复制` (zh:170).
- Buttons, **logged in**: neutral `复制`, negative `订阅` (zh:879) pushes the tag to "watched", positive `排除` (zh:880) pushes it to "hidden" (`requestTag`, GLD:115-141).

### A.8 Comments preview (`res/layout/gallery_detail_comments.xml`)

Root vertical LinearLayout `@+id/comments`, match / wrap, padding **16dp**, `divider=@drawable/spacer_keyline`, `showDividers=middle` (so 16dp gap between comment rows) (19-25). Last child `TextView comments_text` (27-32): wrap/wrap, centred, colour `textColorThemeAccent`. Comment rows are inserted **before** it (GDS:1158, 1174).

- Whole block is clickable with ripple. Tap pushes **GalleryCommentsScene** with a result request code, args: `api_uid`, `api_key`, `gid`, `token`, `comment_list` (GDS:1570-1582). When it returns OK, the preview is rebound with the returned list (GDS:1807-1818).
- Setting `show_gallery_comment` (default true, ST:1411-1418) off: the whole block and its text are `GONE` (GDS:641-644).
- Rows (GDS:1151-1184): at most **2** comments (`maxShowCount = 2`). Each row inflates `item_gallery_comment` (A.8.1) with `user`, `time` (`ReadableTime.getTimeAgo`), and body rendered from HTML (with inline images via `URLImageGetter`), `maxLines=5`. No score, no vote UI here.
- Footer text:

| Condition | zh | zh line |
|---|---|---|
| No comments | 暂无评论 | 256 |
| 1 or 2 comments | 已显示所有评论 | 257 |
| More than 2 | 查看更多评论 | 258 |

Note `comments.length` here is the loaded preview list; the footer is chosen only by count, not by `hasMore` (GDS:1161-1168).

#### A.8.1 Comment row (`res/layout/item_gallery_comment.xml:18-48`)

Shared with GalleryCommentsScene (C.3). RelativeLayout, match / wrap, padding L/R 16dp, T/B **8dp**.
- `user` TextView (27-30): wrap/wrap, top-left. No colour or size set (**not found**; platform default).
- `time` TextView (32-36): wrap/wrap, align parent right.
- `comment` `LinkifyTextView` (38-46): wrap/wrap, alignLeft `user`, below `user`, marginTop **8dp**, `ellipsize=end`, colour `textColorPrimary`. Size not set (**not found**; platform default).

### A.9 Previews block (`res/layout/gallery_detail_previews.xml`)

Root vertical LinearLayout `@+id/previews`, match / wrap, padding **16dp**, `divider=spacer_keyline`, `showDividers=middle` (19-26). Whole block is clickable with ripple (GDS:656-657); tap pushes **GalleryPreviewsScene** with arg `gallery_info` = the `GalleryDetail` (GDS:1583-1588).

Children:
1. `SimpleGridAutoSpanLayout grid_layout` (28-35): match / wrap, `layerType=hardware`, XML `columnCount=3`, `itemMargin=8dp`. At bind time the column count is replaced: column width = thumb-size setting (A.9.1), strategy `STRATEGY_SUITABLE_SIZE` (GDS:1198-1200). Number of columns = `getSpanCountForSuitableSize(innerWidth, columnWidth)`: take `span = floor(total / single)` (min 1); choose between `span` and `span+1` whichever leaves the smaller relative deviation (SGAS:123-137). Item width = `(width - padding - (cols - 1) * 8dp) / cols`, row gap 8dp (SGL:138, 181-184).
2. `TextView preview_text` (37-42): wrap/wrap, centred, colour `textColorThemeAccent`.

Content (GDS:1187-1264):
- The grid shows **all** previews in the loaded first page (`previewSet.size()`), not a fixed cap. Typically 20 (default server page) up to 40. The "27" and "40" caps in the comments are dead code (GDS:1202-1206).
- Each cell is `res/layout/item_gallery_preview.xml:18-40`: vertical LinearLayout, match / wrap. `FixedThumb image` (24-32), match width, wrap height, aspect 0.667 (width / height), `minAspect 0.5`, `maxAspect 0.8` (so the cell height follows the image but is clamped to 1.25x to 2x width) (FixedThumb.java:30-31, 50-51, 66-67); long-press retry on load error (`retryType=longClick`). Below it `TextView text` (34-38), match width, centred, **page number** = `position + 1`.
- Images load for the first 12 cells at once; later cells are delayed 50ms each, capped at 500ms (GDS:1229-1263).
- Tap a cell: start `GalleryActivity` (reader) with `KEY_PAGE = index` (GDS:1604-1613).
- Footer text:

| Condition | zh | zh line |
|---|---|---|
| `previewPages <= 0` or empty set | 没有预览 | 259 |
| `previewPages == 1` | 已显示所有预览 | 260 |
| `previewPages > 1` | 查看更多预览 | 261 |

The "more previews" entry is this accent-coloured text line plus the block tap. It is **not** a button or a cell in the grid.

#### A.9.1 Thumb size setting

`Settings.getThumbSizeResId` (ST:477-488): value 0 = `gallery_grid_column_width_large` 160dp, 1 (default) = middle **120dp**, 2 = small **80dp** (dimens:70-72). Labels `大` / `中` / `小` (zh:524-526), title `缩略图大小` (zh:523). The same value drives the detail grid and the previews scene.

### A.10 Tablet and landscape overrides for the detail scene

- No `layout-land`, `layout-sw600dp`, `layout-sw720dp` variants exist for any detail layout. `res/layout-land/` holds only `activity_set_security.xml`. `res/layout-v21/` holds drawer_list, drawer_list_rv, preference_widget_seekbar, scene_toolbar (none are detail files). **No tablet layout**.
- `values-sw600dp/dimens.xml:20`: `keyline_margin` 24dp. This widens every 16dp padding and margin above to 24dp: header cover margins, info padding, actions row padding and gaps, tags, comments, previews padding, and divider insets.
- `values-sw720dp/dimens.xml`, `values-sw720dp-land/dimens.xml`, `values-land`, `values-large`, `values-sw720dp-w1280dp`: only list/grid margins and preference widths (values-sw720dp-land:21-29, values-land:21, values-large:21, values-sw720dp-w1280dp:21). **Nothing for detail.**
- Content is full width on every device. There is no max-width column and no two-pane split. On a wide screen the header block, action row (centred), tag rows and the span-based preview grid simply stretch.
- Detail thumb stays 128dp x 192dp on all sizes (dimens:125-126; no override **found**).

---

## B. GalleryInfoScene ("画廊信息")

### B.1 Frame

- `GalleryInfoScene extends ToolbarScene` (GIS:49). Launch mode standard (MA:188). Pushed from the detail info block with arg `gallery_detail` (GDS:1493-1496).
- Toolbar from `scene_toolbar` (TS:49-58; `res/layout-v21/scene_toolbar.xml`): vertical LinearLayout; `Toolbar` height `?attr/actionBarSize`, background `?attr/toolbarColor` (light teal, dark grey_850, black #000000; shell.md 9.3), elevation **8dp**, theme `ThemeOverlay.AppCompat.Dark.ActionBar`, popup theme `?attr/toolbarPopupTheme`; below it a content FrameLayout (weight 1).
- Title `画廊信息` (`gallery_info`, zh:295) (GIS:187). Navigation icon `v_arrow_left_dark_x24` (left arrow) (GIS:188). Navigation click = `onBackPressed` (GIS:`onNavigationClick`). **No menu**, **no FAB**.

### B.2 Content (`res/layout/scene_gallery_info.xml:18-24`)

One `EasyRecyclerView @+id/recycler_view`, match/match, `paddingTop` and `paddingBottom` **16dp** (`keyline_margin`; 24dp at sw600), `clipToPadding=false` (GIS:178). Vertical linear list (GIS:~170).

- Divider: 1dp, colour `?attr/dividerColor`, inset by `keyline_margin` on both sides (GIS:172-176).
- Row selector: ripple over transparent (GIS:177).

Rows (two layouts, same shape):

| Row | Layout | Key cell | Value cell | Text colour |
|---|---|---|---|---|
| Position 0 (header) | `item_gallery_info_header.xml:18-40` | `TextView` **90dp** wide, padding 8dp | wrap, padding 8dp | `textColorSecondary` |
| Positions 1+ | `item_gallery_info_data.xml:18-40` | `TextView` **90dp** wide, padding 8dp | wrap, padding 8dp | `textColorPrimary` |

Both: horizontal LinearLayout, match / wrap, padding L/R 16dp. Text sizes not set (**not found**; platform default). Header row is not enabled (no ripple, not clickable) (GIS:274).

Rows in order (GIS:94-136; keys from zh:297-318, 848):

| Pos | Key (zh) | Value |
|---|---|---|
| 0 | 键 (zh:297) | 值 (zh:298) |
| 1 | Gid (299) | gid |
| 2 | Token (300) | token |
| 3 | 链接 (301) | detail URL |
| 4 | 标题 (302) | `title` |
| 5 | 日文标题 (303) | `titleJpn` |
| 6 | 缩略图 (304) | thumb URL |
| 7 | 分类 (305) | category name |
| 8 | 上传者 (306) | uploader |
| 9 | 上传时间 (307) | posted |
| 10 | 父画廊 (308) | parent URL |
| 11 | 可见性 (309) | visible |
| 12 | 语言 (310) | language |
| 13 | 页数 (311) | pages |
| 14 | 大小 (312) | size |
| 15 | 收藏次数 (313) | favorite count |
| 16 | 收藏 (314) | `true` / `false` |
| 17 | 评价次数 (315) | rating count |
| 18 | 评分 (316) | rating, raw float |
| 19 | 种子个数 (317) | torrent count |
| 20 | 种子 (318) | torrent URL |
| 21 | 收藏画廊 (848) | favourite folder name |

Values are raw strings, no formatting. Long values wrap (no maxLines, no ellipsize).

### B.3 Interactions (GIS:202-221)

- Tap row 0: nothing.
- Tap row 10 (父画廊): `UrlOpener.openUrl(context, value, true)`. The `true` flag means try to open as an in-app gallery link first (behaviour of `UrlOpener` is **not found** in this pass).
- Tap any other row: copy the value to the clipboard, toast `已复制到剪切板` (zh:296). For row 3 (链接) the clipboard hash is also saved so the app's clipboard URL detector will not offer to open it (GIS:211-213).
- No long-press.
- No loading or error state. The list is built from the detail that was passed in.

---

## C. GalleryCommentsScene ("画廊评论")

### C.1 Frame and args

- `GalleryCommentsScene extends ToolbarScene` (GCS:102). Standard launch (MA:189). Same toolbar as B.1. Title `画廊评论` (`gallery_comments`, zh:321) (GCS:303). Navigation icon left arrow (GCS:304). **No toolbar menu.**
- Args: `api_uid`, `api_key`, `gid`, `token`, `comment_list` (GCS:108-112, 166-177). `mShowAllComments = !commentList.hasMore` (GCS:176).
- On window resume: soft input mode is set to `STATE_HIDDEN | ADJUST_RESIZE`; restored on pause (GCS:342-361).
- Result: whenever the list changes (load more, post, edit, vote), the scene calls `setResult(RESULT_OK, comment_list)` so the detail page preview refreshes (GCS:911-914, 935-937, 996-998).

### C.2 Scene layout (`res/layout/scene_gallery_comments.xml:18-100`)

Root FrameLayout, match/match. Children, bottom to top:

| # | Element / id | Size | Lines | Notes |
|---|---|---|---|---|
| 1 | `EasyRecyclerView recycler_view` | match / match | 25-29 | `clipToPadding=false`. Extra bottom padding `gallery_padding_bottom_fab` **80dp** (dimens:65; GCS:226, 248-249) so the last row clears the FAB. Vertical list |
| 2 | `TextView tip` | **228dp** / wrap, centre | 31-39 | Text `暂时没有评论` (`no_one_comments_gallery`, zh:322); `big_sad_pandroid` top drawable; `TextAppearance.AppCompat.Medium`. Shown instead of the list when there are no comments (GCS:557-567) |
| 3 | `RevealLinearLayout edit_panel` | match / wrap, gravity bottom | 41-81 | **Invisible** by default. The compose bar (C.4) |
| 4 | `FabLayout fab_layout` | match / match | 83-99 | Padding right and bottom `corner_fab_margin` **16dp** (dimens:121). One FAB |

List decoration (GCS:240-247): 1dp divider, colour `?attr/dividerColor`, **last divider shown**, no inset. Ripple selector. Change animations off.

FAB (90-97): `FloatingActionButton`, wrap/wrap (standard 56dp), icon `v_reply_dark_x24` (reply arrow), `backgroundTint=?attr/widgetColorThemePrimary` (light teal, dark grey_700 #616161, black grey_850 #323232; shell.md 9.3), style `Widget.Design.FloatingActionButton`. It sits bottom-right, 16dp from the edges. No label.

### C.3 List items (`ActualCommentHolder`, GCS:784-830)

Layout is `item_gallery_comment.xml` (A.8.1): `user`, `time` (relative time such as "3 hours ago" via `ReadableTime.getTimeAgo`), and body. No maxLines in this scene, so the body is the full comment. Body is HTML with inline images; links are underlined and clickable (`LinkifyTextView`, `TextUrl.handleTextUrl`).

Body suffixes (GCS:797-823):
- If the comment has an id and a non-zero score: append two spaces then the score, `+N` or `-N` (negative shows its own minus), **bold**, **0.8x size**, colour `?android:attr/textColorSecondary`.
- If the comment was edited: append a blank line then `上次修改时间：%s` (zh:340), bold, 0.8x size, `textColorSecondary`, with the relative time.

Other row types:
- "More" row (`item_gallery_comment_more.xml:18-31`): FrameLayout match / wrap, padding 16dp, centred text `点击加载更多评论` (zh:339). Present as the last row when `commentList.hasMore` (GCS:880-887). Tap reloads the detail with `all comments` set and replaces the list (GCS:538-552).
- Progress row (`item_gallery_comment_progress.xml:17-30`): FrameLayout match / wrap, padding 16dp, centred `ProgressView`. Replaces the "more" row while loading (GCS:891-897).

There is **no avatar, no inline vote buttons and no reply button on the row**. Vote, edit and the rest live in a dialog.

### C.4 Item tap and dialog (GCS:522-555, 450-519)

- Tap a row: if the touch was on a link, open the URL via `UrlOpener.openUrl(activity, url, true)`. Otherwise show an `AlertDialog` list (no title) with these items, in order:

| Item | zh | zh line | Shown when | Action |
|---|---|---|---|---|
| copy | 复制评论文字 | 325 | always | Copy raw comment HTML text, toast `已复制到剪切板` |
| blacklist | 加入黑名单 | 703 | always | Insert into local blacklist, remove the comment from the list at once |
| edit | 修改评论 | 326 | `comment.editable` | Load the editable text and open the compose bar (C.5) |
| vote up | 深表赞同 / 不再深表赞同 | 329 / 330 | `voteUpAble`; label flips if `voteUpEd` | POST vote +1 |
| vote down | 垃圾评论 / 不是垃圾评论 | 331 / 332 | `voteDownAble`; label flips if `voteDownEd` | POST vote -1 |
| vote status | 查看投票情况 | 338 | `voteState` non-empty | Dialog listing "user / vote" rows (C.6) |

- Vote result toasts: `已深表赞同` (333), `已不再深表赞同` (334), `已钦定为垃圾评论` (335), `已不再钦定为垃圾评论` (336), failure `投票失败` (337). On success the row's score and flags update in place (GCS:964-999).
- There is no long-press handler on rows.

### C.5 Compose (edit panel) (`scene_gallery_comments.xml:41-81`)

`RevealLinearLayout edit_panel`: vertical, match / wrap, gravity bottom, `visibility=invisible`.
1. Shadow `View` (49-52): match width, **4dp** high, background `shadow_top` (vertical gradient transparent to `shadow_light` #38000000; `res/drawable/shadow_top.xml`, colors:176).
2. Horizontal LinearLayout (54-80), background `?attr/contentColorThemePrimary` (light teal #009688, dark grey_825, black #000000; themes:44, 115, 181):
   - `EditText edit_text` (60-71): width 0dp weight 1, wrap height, **minHeight 56dp**, **maxHeight 112dp**, `gravity=left|center_vertical`, no background, **padding 16dp**, `inputType=textMultiLine`, theme `CommentEditText` (colorAccent white, so cursor and handles are white; themes:262-266). No hint text (**not found**).
   - `ImageView send` (73-78): **56dp x 56dp**, gravity bottom, padding 16dp. Icon `v_send_dark_x24` for a new comment, `v_pencil_dark_x24` when editing (GCS:233-234, 569-581).

Flow:
- Tap FAB: if not animating, set mode "new comment", run **show** animation (GCS:730-734, 599-635): FAB slides to the centre of the panel while scaling to 0 (300ms, slow-fast-slow), then it hides and the panel appears with a circular reveal from its centre (300ms). `mInAnimation` blocks taps meanwhile.
- Tap send: ignore while animating; ignore if text empty (no message); needs a gallery URL. Post the comment (or the edit if `mCommentId != 0`), **hide the soft keyboard and hide the panel with animation** (GCS:735-756). The panel closes at once, before the server answers.
  - Success: toast `评论成功` (zh:323) or `评论已被修改` (zh:327); list is replaced; the text field is cleared; result is returned to detail (GCS:928-945, 1043).
  - Failure: toast `评论失败` (zh:324) or `修改评论失败` (zh:328) plus the readable error, long. The text is **kept** in the field because it is only cleared on success (GCS:1051-1054).
- Edit: choosing "修改评论" fetches the comment text; on success sets mode "edit" (pencil icon), fills and selects to end, and shows the panel if hidden (GCS:947-958).
- Hide animation (GCS:650-694): panel shrinks with a reverse circular reveal (300ms), then the FAB reappears: scales from 0 and rotates from -45 degrees to 0 at the panel centre, then moves to its place (300ms).
- Keyboard: a global layout listener lifts the panel by the keyboard height (as `bottomMargin`). Height changes under 15% of the root are ignored (GCS:307-340). Both `edit_panel` and `fab_layout` are registered as "above snack" views, so snackbars and tips float above them (GCS:259-260).

### C.6 Back while composing (GCS:762-772)

`onBackPressed` (also used by the toolbar arrow):
1. If an animation is running: do nothing.
2. If the compose panel is visible: **hide the panel with animation and stay on the scene.** The typed text is **not cleared** and no confirm dialog appears. The FAB comes back. Opening the panel again shows the same text (the EditText is not reset; only a successful post clears it, GCS:940-942). If edit mode was active, `mCommentId` stays set until the next FAB tap resets it to 0 (`prepareNewComment`, GCS:569-574).
3. Else finish the scene.

Note the soft keyboard is **not** explicitly hidden in the back path (only on send, GCS:753). The window uses `ADJUST_RESIZE` (GCS:348-350).

### C.7 Vote status dialog (GCS:398-448)

`AlertDialog` with a recycler list. Each row is `item_drawer_favorites` (**layout not read, see F**): key = user name, value = vote value. Divider 1dp `dividerColor`, inset `dialogPreferredPadding`. No title. The server string is split on commas; each part split at the last space into user and vote.

### C.8 Tablet / landscape for comments

No `layout-*` overrides (see A.10). `keyline_margin` 24dp at sw600 affects row padding (`item_gallery_comment`, `item_gallery_comment_more`, `item_gallery_comment_progress`) and the compose field padding. Compose bar and FAB are not width-limited; the bar spans the full width.

---

## D. GalleryPreviewsScene ("画廊预览")

### D.1 Frame

- `GalleryPreviewsScene extends ToolbarScene` (GPS:68). Standard launch (MA:190). Pushed from the detail previews block with arg `gallery_info` (GDS:1583-1588). Not saved across process restore (GPS:93-134 commented).
- Toolbar as B.1. Title `画廊预览` (`gallery_previews`, zh:343) (GPS:194). Navigation arrow (GPS:195), back via `onBackPressed` (GPS:231-234).
- Menu (`res/menu/scene_gallery_previews.xml:18-28`): one item `action_go_to`, title `跳页` (zh:344), icon `v_go_to_dark_x24`, `showAsAction=ifRoom`. Shows as an icon in the toolbar.

### D.2 Content

`res/layout/scene_gallery_previews.xml:18-22`: a single `ContentLayout content_layout`, match/match. ContentLayout structure (progress, tip, refresh layout, recycler, fast scroller) is in `shell.md` section 6 and `gallery-list.md` (lines 350-374). Fast scroller is **hidden** here (`hideFastScroll`, GPS:142).

Grid (GPS:149-160):
- Layout manager `AutoGridLayoutManager(columnWidth)`, strategy `STRATEGY_SUITABLE_SIZE`. Column width = thumb-size setting: **160dp** (large), **120dp** (middle, default), **80dp** (small) (A.9.1; GPS:151-153). Column count follows the same "suitable size" rule as A.9 over the available width. **Number of columns on a given screen is therefore derived, not fixed**; examples: 390dp wide phone at 120dp gives 3 columns (390 / 120 = 3.25, deviation test picks 3).
- `MarginItemDecoration` with **4dp** on all sides, `clipToPadding=false`, paddings applied to the recycler (GPS:155-160).
- Cell = `item_gallery_preview.xml` (A.9): `FixedThumb` aspect 0.667 clamped 0.5-0.8, number label below, centred. Label = `preview.getPosition() + 1` (GPS:291).
- Tap a cell (GPS:236-255): start `GalleryActivity` (`ACTION_EH`, `DATA_IN_EVENT=true`) and post a sticky `GalleryActivityEvent(position, galleryInfo)` so the reader opens at that page. No scene is pushed.

### D.3 Paging

- Data comes in **server preview pages** (`url ... ?p=N`), each with 20 to 40 thumbs (GPS:316, 338). The first page loads on first open (`firstRefresh`, GPS:166-169).
- Paging behaviour (pull up for next page, pull down for previous, footer spinner, page tip) is inherited from `ContentLayout.ContentHelper`. Details are in `gallery-list.md` lines 350-374 and not repeated here.
- Loading: ContentLayout progress spinner. Error: ContentLayout tip with the readable error, and error text `找不到画廊` if gallery info is missing (GPS:308-312).

### D.4 Go-to dialog (GPS:204-227, 434-486; `res/layout/dialog_go_to.xml`)

- Shown only if the total page count > 0 and the helper `canGoTo()`.
- `AlertDialog`, title `跳页` (zh:344), view `dialog_go_to`, positive button OK only (no cancel button).
- Content: horizontal LinearLayout, padding top/left/right **16dp**. Left `TextView start` 32dp wide, centred, text `1`. Middle `Slider` (style `Slider`, width 0dp weight 1, height **48dp**) range 1 to `pages`, initial = current top page + 1. Right `TextView end` 32dp wide, centred, text = total pages.
- OK: page = progress - 1; if in range, `helper.goTo(page)` and dismiss; else tip `越界` (zh:90), long.
- No text field to type a number (slider only).

### D.5 Tablet / landscape for previews

No layout overrides. Columns change with width because of the suitable-size rule. The 4dp item decoration does not scale. `keyline_margin` is not used here.

---

## E. Cross-screen navigation summary

| From | Control | To | Launch / mechanism |
|---|---|---|---|
| Detail | 阅读 button; preview cell (page index) | GalleryActivity (reader Activity) | `startActivity(intent)` |
| Detail | info block | GalleryInfoScene | scene push, standard |
| Detail | comments block | GalleryCommentsScene | scene push, standard, with result code 0 |
| Detail | previews block | GalleryPreviewsScene | scene push, standard |
| Detail | tag chip / uploader / category / 相似画廊 / 搜索封面 | GalleryListScene (`SINGLE_TOP`) with a `ListUrlBuilder` | scene push; new instance above detail |
| Detail | 点击查看新的画廊版本 | GalleryDetailScene (standard) for the chosen version | scene push |
| Info | 父画廊 row | `UrlOpener` | may open another detail |
| Previews | cell | GalleryActivity at `position` | `startActivity` + sticky event |
| Comments | row link | `UrlOpener` | |

---

## F. Not found and open items

**Not found / not read in this pass**

1. Text sizes for the detail info cells, action labels, `user`, `time`, comment body, GalleryInfo rows, preview page number, category label: the XML sets none. They use the platform TextView default (about 14sp). No app-level `textAppearance` override was found for them.
2. Edit-panel hint text: none set in layout or code.
3. Dark and black theme value of `textColorThemePrimary2` (colour of the "new version" button text): only defined for the light theme (themes:38).
4. Torrent dialog row layout and the torrent download notification UI (`dialog_torrent_list` row, TDC:97-379 beyond the first lines). Archiver download dialog (`ArchiverDownloadDialog`) contents. H@H archive row layout (`item_select_dialog`).
5. zh text for archive success/failure toasts is known (`开始下载压缩包` zh:839, `无法下载压缩包` zh:840, `下载压缩包需要 H@H 客户端` zh:842) but the archiver dialog itself was not read.
6. `item_drawer_favorites` layout (used by the vote status dialog).
7. `UrlOpener.openUrl(..., true)` semantics (whether it routes gallery links to a new detail scene).
8. Cover search with no cached cover: no user feedback found.
9. `ContentLayout` paging gesture details for the previews scene are only referenced, not re-read.
10. Whether the nav drawer exists on the detail scene on tablets. The scene sets a drawer gesture blocker over the action row (GDS:530-555); no permanent drawer was found (also noted in shell.md 9.4).
11. Dark-theme `RatingBar` star colour is the same yellow in every theme (`RatingBarTheme`, themes:268-271); no per-theme variant found.
12. Tablet or landscape specific layouts for any of the four screens: **none exist** (A.10, C.8, D.5). Only `keyline_margin` 24dp at sw600 differs.
13. Shared-element transition details when opening detail from the list (`EnterGalleryDetailTransaction`) were not read; the exit transaction is in GDS:1979-2003.
14. Rating bar step: the repo sets no `stepSize` or `numStars`; the effective step is the AppCompat default (not verified by running).
15. The exact behaviour of `ReadableTime.getTimeAgo` strings and the format of `posted` (server string used as is).
