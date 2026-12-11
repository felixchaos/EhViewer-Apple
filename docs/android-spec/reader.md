# Image reader: Android UI spec (EhViewer 2.0.2.x fork)

Scope: the image reader `GalleryActivity` and the GL gallery it draws with (`com.hippo.lib.glgallery`): entry points, chrome, reading modes, gestures, page loading, the read-settings dialog ("菜单"), progress, back, tablet. The iOS comparison is in the last part, **iOS gaps**.

Read-only reference: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7`. Nothing was built or run.

## 0. Conventions and aliases

All Android citations are relative to `app/src/main/` unless shown otherwise. `(file:line)` = line number.

| Alias | File |
|---|---|
| GA | java/com/hippo/ehviewer/ui/GalleryActivity.java |
| GV | java/com/hippo/lib/glgallery/GalleryView.java |
| PLM | java/com/hippo/lib/glgallery/PagerLayoutManager.java (left-to-right, right-to-left) |
| SLM | java/com/hippo/lib/glgallery/ScrollLayoutManager.java (top-to-bottom) |
| IV | java/com/hippo/lib/glgallery/ImageView.java |
| GPV | java/com/hippo/lib/glgallery/GalleryPageView.java |
| SA | java/com/hippo/lib/glgallery/SimpleAdapter.java |
| GR | java/com/hippo/lib/glgallery/GestureRecognizer.java |
| EGP | java/com/hippo/ehviewer/gallery/EhGalleryProvider.java |
| SQ | java/com/hippo/ehviewer/spider/SpiderQueen.java |
| GH | java/com/hippo/ehviewer/widget/GalleryHeader.java |
| GGV | java/com/hippo/ehviewer/widget/GalleryGuideView.java |
| SBP | java/com/hippo/ehviewer/widget/SeekBarPanel.java |
| RSB | java/com/hippo/ehviewer/widget/ReversibleSeekBar.java |
| BV | java/com/hippo/widget/BatteryView.java |
| TC | java/com/hippo/widget/TextClock.java |
| ST | java/com/hippo/ehviewer/Settings.java |
| GDS | java/com/hippo/ehviewer/ui/scene/gallery/detail/GalleryDetailScene.java |
| GPS | java/com/hippo/ehviewer/ui/scene/GalleryPreviewsScene.java |
| GLS | java/com/hippo/ehviewer/ui/scene/gallery/list/GalleryListScene.java |
| DS | java/com/hippo/ehviewer/ui/scene/download/DownloadsScene.java |
| DPC | java/com/hippo/ehviewer/ui/scene/download/part/DownloadPaginationController.kt |
| DBA | java/com/hippo/ehviewer/ui/scene/download/part/DownloadBatchActions.kt |
| AG | res/layout/activity_gallery.xml |
| DGM | res/layout/dialog_gallery_menu.xml (read-settings dialog) |
| MF | AndroidManifest.xml |
| zh:N | `res/values-zh-rCN/strings.xml` line N |
| arr | `res/values/arrays.xml` |
| dimens, colors, themes | `res/values/<name>.xml` unless a qualifier folder is named |

Unconfirmed items are marked **unconfirmed** and collected in section L.

Key global facts:
- The reader is a separate Activity, not a scene. `launchMode=singleTask`, `configChanges="screenSize|uiMode"` (MF:124-129). Rotation is not in `configChanges`, so a rotation **recreates** the Activity; the page survives through saved state (GA:302-323, 360-364).
- The reader has **no toolbar, no title, no back button, no page grid and no go-to dialog.** Its only on-screen controls are the info header, the seek-bar panel and the auto-turn button (AG:17-132).
- Everything is drawn by one OpenGL view. If EGL is unavailable a fallback page shows instead (A.4).

---

## A. Opening the reader

### A.1 Intent and arguments

| Key | Constant | Meaning | Cite |
|---|---|---|---|
| action | `ACTION_EH` = `"eh"` | online or downloaded E-Hentai gallery; provider `EhGalleryProvider` | GA:120, 255-258 |
| action | `ACTION_DIR` = `"dir"` + `filename` | local folder; provider `DirGalleryProvider`. **No caller found** in the app | GA:119, 251-254 |
| action | `Intent.ACTION_VIEW` + data URI | archive file; provider `ArchiveGalleryProvider` ("Only support zip now") | GA:259-263 |
| `gallery_info` | `KEY_GALLERY_INFO` | parcelable `GalleryInfo` (or `DownloadInfo`) | GA:125, 293 |
| `page` | `KEY_PAGE` | 0-based start page; `-1` (absent) = resume | GA:127, 298 |
| `data_in_event` | `DATA_IN_EVENT` | true = gallery and page arrive by a sticky EventBus `GalleryActivityEvent(pagePosition, galleryInfo)` instead of extras | GA:126, 272-281, 294-297 |

If no provider can be built: the Activity finishes, except in the event path, where it waits for the sticky event (GA:349-355).

### A.2 Entry points

| From | Control | Extras | Start page | Cite |
|---|---|---|---|---|
| Gallery detail | 阅读 button (zh:242) | `gallery_info` | resume | GDS:1480-1492 |
| Gallery detail | preview thumbnail | `gallery_info`, `page`=index | that page | GDS:1604-1613 |
| Previews scene (画廊预览) | thumbnail | `data_in_event`=true + sticky event | that page | GPS:243-248 |
| Gallery list | long-press dialog, item 0 阅读 | `gallery_info` | resume | GLS:1340-1343 |
| Downloads | row tap (not in choice mode) | `gallery_info` = `DownloadInfo`; launched **for result** | resume | DS:767-821 |
| Downloads | row tap on an imported archive (`archiveUri` starts with `content://`) | `ACTION_VIEW` + archive URI. Checks access first; toasts `压缩包文件无法访问` (zh:997) or `访问压缩包的权限已丢失，请重新导入压缩包文件。` (zh:992) | provider default (0) | DS:787-816 |
| Downloads | "random" action | random download, for result | resume | DBA:234-247 |
| Other apps | VIEW intent on `.zip/.rar/.7z` or archive MIME types | `ACTION_VIEW` | provider default | MF:130-160 |
| History | none. Row tap opens detail; long press offers only 下载 / 收藏 | n/a | n/a | library.md C3; arr:324-327 |

No entry point writes history. History is written when gallery detail opens (GDS:336-351) or a download starts (DownloadManager.java:420); the reader never calls `putHistoryInfo`.

### A.3 Start page

`startPage = KEY_PAGE >= 0 ? KEY_PAGE : provider.getStartPage()`; after recreation `startPage = saved KEY_CURRENT_INDEX` (GA:358-364). For `ACTION_EH`, `getStartPage` = saved progress (I.1); other providers return 0 (`GalleryProvider2.java:35-37`). The value is clamped to `>= 0` (GV:319) and to the page count once known (PLM:362-374).

### A.4 Activity setup and fallback

- Theme: always a dark reader theme. Light and Dark app themes both use `AppTheme.Gallery` (parent `AppTheme.Dark`); Black uses `AppTheme.Gallery.Black` (GA:233-244; themes:232-242).
- `onCreate` applies, in order: fullscreen flags, provider start, GL view, header widgets visibility, seek panel, keep-screen-on, refresh rate, orientation, lightness, cutout, guide (GA:327-461).
- EGL check (GA:366-370, 463-484). On failure: layout `activity_gallery_fallback.xml` with title `OpenGL 渲染器不可用` (zh:104), message `当前设备暂时无法初始化 EGL。请返回后稍后重试。` (zh:105), button `返回` (zh:106) that finishes; toast `GL 渲染失败，已切换到安全占位页` (zh:107), long (GA:486-492).
- Pause/resume pause and resume the GL view; resume re-applies the refresh rate (GA:541-558).

---

## B. Layout and chrome

### B.1 Layer stack (`AG`, bottom to top)

| # | View / id | Size, position | Role | Lines |
|---|---|---|---|---|
| 1 | `GLRootView` `gl_root_view` | match / match | pages, progress, errors, edge glow | AG:24-27 |
| 2 | `GalleryHeader` `gallery_header` | match / wrap, gravity top | battery (left), progress (centre), clock (right) | AG:29-67 |
| 3 | vertical `LinearLayout`, gravity bottom, `fitsSystemWindows=true` | match / wrap | auto-turn button above the seek panel | AG:69-125 |
| 4 | `ColorView` `mask` | match / match | black dimming mask for brightness < 100 (B.7) | AG:127-130 |
| 5 | `GalleryGuideView` (first run only) | added to `main` last | tutorial overlay (B.8) | GA:457-460 |

### B.2 Reader colours (all from `GA:376`)

| Item | Value | Cite |
|---|---|---|
| Page background | `colorBackground`: grey_850 **#323232** (Light and Dark app themes); **#000000** (Black) | themes:103, 169; colors:96 |
| Seek panel background | `gallerySliderBackgroundColor`: grey_800 **#424242**; Black theme grey_900 **#212121** | themes:233, 241; colors:179-180, 98, 94 |
| Edge glow | `colorEdgeEffect` grey_500 at alpha 0x33 | GA:376; themes:106, 172 |
| Loading ring | `colorPrimary` teal **#009688**, 56dp | GA:376; dimens:149; colors:78, 129 |
| Placeholder page number | `textColorSecondary`, **56sp** | dimens:150 |
| Error text | red_500 **#F44336**, **24sp** | dimens:151; colors:77 |
| Header text | `textColorSecondary`; progress text has a 0.5dp black stroke | AG:42, 51-53 |

### B.3 Info header (clock / progress / battery)

- Always on screen when enabled. It is **not** tied to the seek panel and is never hidden by taps (GA:392-398, 1319-1327).
- Positions: battery left, margin-left 12dp; progress centred; clock right, margin-right 12dp; all margin-top 12dp (`gallery_widget_margin_h/v`, dimens:129-130; AG:35-65). Text size not set (**unconfirmed**: platform default, about 14sp).
- Progress text: `"<current+1>/<total>"` with no spaces; empty while the page count is unknown (GA:721-731).
- Clock: `hh:mm a` or `HH:mm` per the system 24-hour setting (TC:40-44, 108-118).
- Battery: battery drawable + `"<level>%"`, drawablePadding 4dp. Text turns red_500 when level <= 15 and not charging; a charging animation runs while charging and below 100 (BV:48-75; `BatteryDrawable.java:34`).
- Display cutout (API 28+): layout mode `SHORT_EDGES`; if the centre text hits a cutout, all three move down below it; otherwise battery and clock are pushed sideways off the cutout (GA:446-455; GH:83-135, 150-164).
- Visibility switches: 显示时钟 / 显示进度 / 显示电量 (G).

### B.4 Seek panel and auto-turn button

Seek panel `SeekBarPanel seek_bar_panel` (AG:87-124): full width, flush with the bottom (inside system insets), padding L/R 16dp, starts `invisible`.

| Child | Size | Content | Lines |
|---|---|---|---|
| `TextView left` | 32dp wide, centred | LTR: current page (1-based); RTL: total | AG:97-102; GA:739-751 |
| `ReversibleSeekBar seek_bar` | weight 1 inside a 48dp-high frame | range 0..total-1; reversed track in RTL | AG:104-115; GA:744-753; RSB:41-48 |
| `TextView right` | 32dp wide, centred | LTR: total; RTL: current page | AG:117-122 |

- A touch anywhere on the panel is forwarded to the seek bar (SBP:53-62).
- While dragging, only the current-page label updates (GA:756-768). The page changes **on release** (`setCurrentPage(progress)`, no animation) (GA:775-782).
- Touch-down cancels the auto-hide timer; release re-arms it for 3 s (GA:770-777).
- Vertical mode uses the left-to-right labels and track.

Auto-turn button `ImageView auto_transfer` (AG:76-85): 45 x 45dp, gravity end, margin-end 16dp, margin-bottom 12dp, directly above the panel, starts `invisible`. Icon `ic_start_play_24` (stopped) / `ic_pause_circle` (running). Tap toggles auto-turn (D.6).

### B.5 Show / hide rules

| Trigger | Effect | Cite |
|---|---|---|
| Reader opens | panel and button hidden | AG:83, 95 |
| Tap in the slider zone (D.1) | toggle both. Showing posts a hide after **3000 ms**. Ignored while the page count is unknown | GA:131, 1366-1381 |
| Animation | panel slides up from its height, button slides in from the right; **150 ms**; show fast-slow, hide slow-fast | GA:130, 868-916 |
| Page turns, menu dialog, long press | no effect on the panel | GA:784-836 |
| Header | never toggled | B.3 |

### B.6 System bars and fullscreen (全屏, default on)

- On: translucent status and navigation flags; immersive-sticky; bars hidden at start (GA:328-332, 383-390). Showing the seek panel **also shows the system bars**; hiding hides them (GA:889-892, 912-915). Window focus regain re-applies the last state after 300 ms (GA:560-573).
- Off: normal bars; status bar colour from the theme.
- Changing 全屏 in the dialog recreates the Activity (GA:1336-1338).

### B.7 Screen lightness (自定义屏幕亮度 / 屏幕亮度)

`setScreenLightness(enable, 0..200)` (GA:921-944):
- Off: mask transparent, window brightness = system.
- On, value > 100: mask transparent, window brightness = `(value-100)/100`, min 0.01.
- On, value <= 100: window brightness 0.01 **plus** a black mask with alpha `lerp(0xDE, 0x00, value/100)`. Default 50 gives alpha 0x6F (about 43%).
- Window brightness only affects this window; it ends with the Activity.

### B.8 First-run guide (`GalleryGuideView`)

- Shown when `guide_gallery` is true (default true; forced true again for upgrades from version < 52) (ST:1336-1345; GA:457-460; EhApplication.java:273-277).
- Background `guideBackgroundColor` #E5303030 (Black #E5000000) (themes:121, 187).
- Step 1: lines 3dp wide in `guideTitleColor` mark the zones; labels `翻页` left and right (zh:804-805), `菜单` top-centre (zh:806), `进度条` bottom-centre (zh:807) (GGV:91-98, 107-185; `widget_gallery_guide_1.xml`).
- Step 2: full-screen text `长按打开页面菜单` (zh:808) (`widget_gallery_guide_2.xml`).
- Tap anywhere advances; tap on step 2 saves `guide_gallery=false` and removes the view (GGV:188-200).

---

## C. Reading modes

### C.1 Reading direction (阅读方向, zh:568; default **从右至左**, ST:601-611)

| Value | zh | Layout manager | Left zone / swipe right | Right zone / swipe left | Cite |
|---|---|---|---|---|---|
| 0 `LAYOUT_LEFT_TO_RIGHT` | 从左至右 (zh:569) | pager | previous | next | GV:67; PLM:523-545 |
| 1 `LAYOUT_RIGHT_TO_LEFT` | 从右至左 (zh:570) | pager | next | previous | GV:68; PLM:268-286 |
| 2 `LAYOUT_TOP_TO_BOTTOM` | 从上至下 (zh:571) | continuous scroll | scroll up one screen | scroll down one screen | GV:69; SLM:870-978 |

Switching direction keeps the current page (GV:814-861).

### C.2 Page scaling (页面缩放, zh:572; default **匹配屏幕**, ST:613-623). Pager modes only.

| Value | zh | Base scale | Cite |
|---|---|---|---|
| 0 | 原始尺寸 (zh:573) | 1.0 (one image pixel per screen pixel) | IV:376-380 |
| 1 | 匹配宽度 (zh:574) | screenW / imageW | IV:381-385 |
| 2 | 匹配长度 (zh:575) | screenH / imageH | IV:386-390 |
| 3 | 匹配屏幕 (zh:576) | min of the two | IV:391-404 |
| 4 | 固定缩放 (zh:577) | the last pinch scale (starts at 1.0); every new page uses it | IV:405-409; PLM:701-708 |

All scales clamp to 0.1x..10x (IV:33-34, 413-422).

### C.3 Start position (开页位置, zh:578; default **右上角**, ST:625-635). Pager modes only.

左上角 / 右上角 / 左下角 / 右下角 / 中心 (zh:579-582, 584), values 0-4 (arr:292-306). It decides which corner of an oversized page is shown first. A page smaller than the screen on an axis is centred on that axis (IV:424-450, 321-354).

### C.4 Page interval (显示页面间隔, zh:589; default **on**, ST:692-701)

On: pager gap **48dp** between pages; scroll-mode gap **28dp** between pages. Off: 0 (GA:376, 1328-1329; dimens:145-146).

### C.5 Pager physics (LTR / RTL)

- Three pages are bound at a time: previous, current, next (PLM:377-394).
- The first move of a drag decides direction: it can move between pages only if `|dx| > 1.5 * |dy|` (PLM:639-641).
- A zoomed or overflowing image scrolls first; the rest of the drag moves to the neighbour page (PLM:629-676).
- On release the page turns if the drag passed the page interval (48dp, or any distance with the interval off); otherwise it snaps back. Duration `(1 + 7*|offset|/(width+gap)) * 100` ms (PLM:433-456).
- A fling scrolls only inside the zoomed image; **a fling never turns the page** (PLM:684-694).
- Tap zones, keys, auto-turn and the seek bar change pages **instantly**, without a slide (PLM:809-858).
- At the first or last page an edge glow plays instead (PLM:735-779).
- A newly shown image fades in over 300 ms (IV:48, 70-73, 216).

### C.6 Continuous scroll (从上至下)

- Pages are fit-to-width at the current zoom; **page scaling and start position are ignored** (SLM:193, 224-236).
- Placeholder pages are at least 256dp high (GA:376; dimens:147; GPV:95-104).
- The current page is the first page any part of which is on screen (SLM:210-217, 995-1003).
- Left / right zone (and keys): scroll by one screen height minus the gap. If a page top or bottom is near, it stops at that edge. At the very top or bottom: edge glow, and auto-turn stops (SLM:870-978).
- Zoom range 1.0x..2.0x; starts at 1.0x for every open (SLM:44-46, 108-110).

---

## D. Gestures and input

### D.1 Tap zones (`onSingleTapConfirmed`, after the double-tap timeout)

Fractions of the GL view (full screen). Checked in this order (GV:83-86, 659-666, 695-721):

| Order | Zone | x | y | Action |
|---|---|---|---|---|
| 1 | error text of a failed page | info block of that page | | retry that page (E.3) |
| 2 | slider | 1/3 .. 2/3 | **1/2 .. 1** | toggle seek panel + auto button (B.5) |
| 3 | menu | 1/3 .. 2/3 | **0 .. 1/2** | open the read-settings dialog (G) |
| 4 | left | 0 .. 1/3 | 0 .. 1 | `onPageLeft` (C.1) |
| 5 | right | 2/3 .. 1 | 0 .. 1 | `onPageRight` (C.1) |

Zones are the same in every direction and at every zoom. A tap that stopped a running scroll or fling is ignored (PLM:426-431, 781-783; GV:696-698).

### D.2 Double tap (`onDoubleTapConfirmed`, on the second finger-up)

- Pager: only when the current page is loaded. Cycles through four sorted scales: 1.0 (pixel), fit width, fit height, `2 * max(fitW, fitH)`, each clamped 0.1-10. It goes to the first stop above the current scale, else back to the smallest. Focus = tap point, 300 ms (PLM:458-477; IV:171-187).
- Scroll mode: toggles 1.0x <-> 2.0x at the tap point, 300 ms (SLM:549-563).
- Ignored while pinching (GV:726-734).

### D.3 Pinch

- Pager: only if the current page is loaded and not between pages; clamp 0.1x..10x absolute. A pinch cannot start after a scroll started in the same gesture (GV:776-785, 805-809; PLM:696-708; IV:523-540).
- Scroll mode: 1.0x..2.0x; keeps the page under the focus in place (SLM:795-830).

### D.4 Long press: page menu

- Any bound page under the finger, **loaded or not** (loading and failed pages too). Ignored while pinching, and when the touch stopped an animation (GV:592-599, 736-753).
- `AlertDialog` list. Title `第 %d 页` (zh:480). No buttons; tap outside dismisses (GA:1134-1167).

| # | Label (zh) | Action | Feedback | Cite |
|---|---|---|---|---|
| 0 | 刷新 (zh:481 -> zh:262) | drop the cached image, force re-download | page shows its loading state | GA:1152-1155 |
| 1 | 分享 (zh:482 -> zh:251) | save to the external temp dir, then share sheet titled `分享图片` (zh:487); MIME from extension, else `image/jpeg` | errors `无法创建临时文件` (zh:96), `无法保存图片` (zh:97), `找不到相应的应用` (zh:81) | GA:969-1006 |
| 2 | 保存 (zh:483) | save to the app's external image folder; media scan | toast `图片已保存至 %s` (zh:488) or `无法保存图片` | GA:1008-1028 |
| 3 | 保存到 … (zh:484) | system "create document" picker (`image/*`, file name `<gid>-<token>-<8-digit page>`) | toast `图片已保存至 %s` | GA:1030-1092; EGP:74-76 |

There is **no copy-link, copy-image or bookmark item**. String `page_menu_add_bookmark` 添加书签 (zh:485) exists but is unused.

### D.5 Hardware input (GA:575-650, 693-719)

| Input | Action | Note |
|---|---|---|
| Volume up / down (when 使用音量键翻页 is on) | up = previous, down = next, in every mode | 反转音量键翻页方向 flips them **only in right-to-left**; in LTR and vertical it has no effect (as coded, GA:580-597). Key-up is also consumed |
| Page Up, D-pad up | previous (vertical: scroll up) | |
| Page Down, D-pad down | next (vertical: scroll down) | |
| D-pad left / right | physical left / right page (C.1) | |
| Space, D-pad centre, Menu | open the read-settings dialog | not "next page" |
| Mouse wheel | wheel up -> next, wheel down -> previous, in LTR and RTL | as coded (GA:698-714); looks inverted, **unconfirmed** on device |

### D.6 Auto page turn (自动翻页)

- Toggle: the auto button (B.4) (GA:406, 660-691).
- Interval `t` = 自动翻页(秒) (0-15, default 2). First turn after `t` s, then every **2t** s (`scheduleWithFixedDelay(initial=t, delay=2t)`) (GA:674-686). With `t = 0` the scheduler throws and the error is swallowed: the icon shows pause but nothing turns (as coded).
- Turns "next" in every direction (RTL: `pageLeft`) (GA:681-685).
- At the last page (or scroll bottom) it stops by itself and the icon resets (GA:838-843; PLM:747-751, 764-768; SLM:880-883, 936-939).
- It keeps running when the seek panel hides.

---

## E. Page loading states

### E.1 Whole gallery (provider size)

| State | Display | Cite |
|---|---|---|
| Page count unknown (`STATE_WAIT`) | centred indeterminate teal ring, 56dp | PLM:318-328 |
| Error (`STATE_ERROR`) | centred red 24sp text: provider error, else `奇怪的错误` (zh:80) | PLM:329-356; GA:376 |
| 0 pages | centred red text `空` (zh:87) | PLM:332-334 |

There is **no retry** for the whole-gallery error: tap zones still run, but the slider zone needs a page count (GA:1367).

### E.2 Per page (`GalleryPageView`, `SimpleAdapter`)

| State | Display | Cite |
|---|---|---|
| Waiting | page number `index+1` (56sp) above an indeterminate ring | SA:44-56, 80-94 |
| Downloading with a known size | page number + determinate ring (percent) | SA:96-110; EGP:167-172 |
| Loaded | image, fades in 300 ms | SA:112-134; IV:216 |
| Failed | page number + red error text (24sp) under it, no ring | SA:136-150; GPV:172-180 |

The info block (number, error, ring) is centred in the page (GPV:47-90).

### E.3 Retry

- Tap the error block of a failed page: `forceRequest(index)` (GV:700-707; GA:1383-1387).
- Long press -> 刷新: clear cache + `forceRequest` (GA:1152-1155).
- A failed page is also re-requested whenever it is bound again (for example by paging away and back): `request()` passes `ignoreError=true` (SQ:526-532, 587-593).
- No visible automatic retry count in the reader (**unconfirmed** whether `SpiderQueen` workers retry internally).

### E.4 Preload

Each request queues the next `preload_image` pages (预载图片, zh:606, default **5**, entries 3/5/7/11/13/17) **forward only** (SQ:180, 603-621; ST:876-885; arr:188-195).

---

## F. Go-to-page

The reader has **no go-to-page dialog and no page grid**. Jumping is the seek bar only (B.4). The `跳页` dialog (zh:344) exists only in the previews scene (detail.md D.4).

---

## G. Read-settings dialog ("菜单")

Opened by the top-centre tap zone or Space / D-pad centre / Menu (D.1, D.5). `AlertDialog`, title `菜单` (zh:486), view `DGM`, **one positive button (OK)**. Nothing applies until OK; dismissing discards changes (GA:1360-1364, 1248-1339).

Body: scroll view, padding `keyline_margin` (16dp; 24dp at sw600dp), dividers `spacer_keyline` between rows (DGM:17-28). The dialog uses the dark reader theme.

| # | Control | Label (zh) | Range / entries | Default | Applies on OK | Cite |
|---|---|---|---|---|---|---|
| 1 | spinner | 屏幕方向 (zh:557) | 系统默认 / 竖屏 / 横屏 / 自动旋转 (zh:558-561) = UNSPECIFIED / SENSOR_PORTRAIT / SENSOR_LANDSCAPE / SENSOR | 系统默认 | `setRequestedOrientation`, this Activity only | DGM:30-51; GA:1294-1310; ST:578-587 |
| 2 | spinner | 阅读方向 (zh:568) | C.1 | 从右至左 | layout mode, slider direction | DGM:53-74; GA:1311, 1332-1334 |
| 3 | spinner | 页面缩放 (zh:572) | C.2 | 匹配屏幕 | all bound pages | DGM:76-97; GA:1312 |
| 4 | spinner | 开页位置 (zh:578) | C.3 | 右上角 | all bound pages | DGM:99-120; GA:1313 |
| 5 | seek bar | 自动翻页(秒) (zh:583) | 0-15, **no value label** | 2 | next start of auto-turn | DGM:122-142; ST:637-646 |
| 6 | switch | 屏幕常亮 (zh:585) | | off | `FLAG_KEEP_SCREEN_ON` | DGM:145-150; GA:1314-1318 |
| 7 | switch | 显示时钟 (zh:586) | | on | header | DGM:152-157 |
| 8 | switch | 显示进度 (zh:587) | | on | header | DGM:159-164 |
| 9 | switch | 显示电量 (zh:588) | | on | header | DGM:166-171 |
| 10 | switch | 显示页面间隔 (zh:589) | | on | 48dp / 28dp gaps | DGM:173-178 |
| 11 | switch | 使用音量键翻页 (zh:590) | | off | D.5 | DGM:180-185 |
| 12 | switch, indented, 12sp | 反转音量键翻页方向 (zh:591) | | off | D.5. **Visible only while row 11 is on** (live) | DGM:187-211; GA:1224-1242 |
| 13 | switch | 全屏 (zh:592) | | on | recreates the Activity if changed | DGM:213-218; GA:1336-1338 |
| 14 | switch | 自定义屏幕亮度 (zh:593) | | off | B.7; enables row 15 live | DGM:220-225; GA:1233 |
| 15 | seek bar (no label) | (屏幕亮度) | 0-200 | 50 | B.7 | DGM:227-231; ST:748-757 |

Not in the dialog (Settings > 阅读 only, see settings.md section 5): 刷新率 (zh:562; system default / 60 / 90 / 120 Hz / 屏幕最高), applied on create and resume (GA:946-967).

---

## H. Other reader-related settings

| Setting | zh | Default | Effect | Cite |
|---|---|---|---|---|
| `preload_image` | 预载图片 / 向后预载 %s 张图片 (zh:606-607) | 5 | E.4 | ST:876-885 |
| `download_thread` | (download settings) | 3 | reader worker count 1-10 | SQ:179; ST:865-874 |
| `read_cache_size` | 阅读缓存大小 (zh:649) | 160 MB | image cache | ST:1214-1219 |
| `show_read_progress` | 显示阅读进度 | on | `X/NP` on list rows (not in the reader) | gallery-list.md:307 |

---

## I. Progress: save and restore

### I.1 Storage

- Unit: `SpiderInfo.startPage` per gallery (`gid`) (SQ:772-802).
- Written on **every current-page change** (`onUpdateCurrentIndex` -> `putStartPage`), asynchronously (GA:784-796; EGP:97-102; SQ:783-802).
- Written to two places: the spider-info disk cache (key = gid), and the `.ehviewer` file in the gallery's download folder **only if that folder already exists** (SQ:941-960).
- Read: the larger `startPage` of the two (SQ:804-833).
- The current page index reaches the listener when the render loop sees a change, including the first page shown (GV:1036-1046).

### I.2 Consumers

| Where | What | Cite |
|---|---|---|
| Reader open | resume page when no `page` extra (A.3) | GA:361 |
| Gallery detail | `"<startPage+1>/<pages>P"`, or `"0/<pages>P"`; refreshed on scene resume | GDS:693-699, 1060-1087 |
| Gallery list rows | `X/NP` | gallery-list.md:307 |
| Downloads | refresh after the reader returns result 909 (`LOCAL_GALLERY_INFO_CHANGE`) with `info` | GA:533-539; DPC:130-150 |
| Reset | Downloads 重置阅读进度; `SpiderQueen.resetReadingProgress(gid)` | library.md:268; SQ:217-227 |

---

## J. Back

- System Back only. `onBackPressed` sets result `LOCAL_GALLERY_INFO_CHANGE` (909) with extra `info`, then finishes (GA:533-539).
- No on-screen back button, no edge swipe, no confirm. Open dialogs close first (platform default).
- On destroy: stop auto-turn, stop the provider (the spider queen is released 3 s later, to survive a recreate) (GA:494-531; EGP:52-61).

---

## K. Tablet and landscape

- No reader layout or dimension overrides exist for `-land`, `-sw600dp` or `-sw720dp` (only `layout-land/` and `layout-v21/` folders exist, neither has reader files). The GL view, header margins (12dp), seek panel (16dp padding, 48dp bar) and auto button (45dp) are the same on every screen.
- No double-page or spread mode exists anywhere in the GL gallery.
- Only difference: the dialog padding `keyline_margin` is 24dp at sw600dp (DGM:27; values-sw600dp/dimens.xml:20).
- Rotation recreates the Activity and keeps the current page (MF:126; GA:302-323, 360-364). 屏幕方向 controls rotation for the reader only.

---

## L. Not confirmed and open items

1. Header text size: not set in XML (platform default assumed).
2. Mouse-wheel direction (D.5) as coded looks inverted; not run.
3. `singleTask` launch mode with no `onNewIntent`: opening a second gallery while a reader instance still exists was not traced.
4. `SpiderQueen` internal retries after a page failure, and 509 handling (`onGet509` is a TODO, EGP:162-165).
5. Auto-turn with interval 0 (D.6): behaviour derived from code only.
6. `ArchiveGalleryProvider` / `DirGalleryProvider` details (password archives, ordering) not read.
7. `BatteryDrawable` charging animation visuals not read.
8. Whether the system dialog Back closes the menu dialog before the Activity: platform default assumed.

---

# iOS gaps

iOS sources (paths relative to `ehviewer apple/`):

| Alias | File |
|---|---|
| IRV | ImageReaderView.swift |
| RVM | ReaderViewModel.swift |
| ZIV | ZoomableImageView.swift |
| RGG | ReaderGestureGuidance.swift (tap map) |
| RPS | ReaderProgressStore.swift |
| RL | ReaderLaunch.swift |
| RLP | ReaderLayoutPreferences.swift |
| RVO | ReaderVolumeOwnership.swift |
| RBO | ReaderBrightnessOwnership.swift |
| RVMS | ReaderVerticalMediaScroll.swift |
| KCC | KeyCommandCatcher.swift |
| AS | ../Packages/EhCore/Sources/EhSettings/AppSettings.swift |
| SRB | Navigation/ScreenRotationSceneBridge.swift |

The iOS reader is a full-screen cover (`fullScreenCover`) or, for direct read from a list, an overlay above the workspace (RL:64-77; MainTabView.swift:214-217). This matches the shell rule that the reader stays a cover (docs/ios-shell-architecture.md rule 7).

## 1. Gaps, ordered by effect on day-to-day reading

| # | Spec | Android | iOS now | Gap |
|---|---|---|---|---|
| 1 | B.4, B.5 | Opens with **no chrome**. Only a flat full-width seek panel + 45dp auto button, toggled by the bottom-centre zone, auto-hidden after 3 s. No top bar | Opens **with chrome shown**: top glass bar (back, title, page grid, gear) and a bottom glass card (page label, slider, total, mode blocks 双页 / direction / 自动) (IRV:49, 1618-1760). The 3 s timeout hides only the bottom card, and only after the first toggle (`readerSeekCycle` starts nil) (IRV:101-109, 314-331, 1629). A forward page turn hides all chrome (IRV:731-733; RVM:299) | Different chrome model and first impression. Android port needs: hidden at open, no top bar, bottom panel + auto button only, both auto-hide 3 s after showing |
| 2 | D.1 | Centre column: top **half** = 菜单 dialog, bottom **half** = seek panel | Centre column: top **third** = settings sheet, lower two thirds = toggle chrome (RGG:37-50) | Zone split differs (1/3 vs 1/2). Sides match (1/3 each, full height) |
| 3 | K | Never shows two pages | Double-page spreads **on by default** when the window is landscape and wider than 700pt (iPad landscape, large iPhones in landscape) (RVM:620-632, 727-753); toggle 双页 in the bottom card (IRV:1740-1744) | iOS-only layout that changes what a page turn does (steps by spread, RVM:242-245) and the indicator ("12–13") (IRV:1703-1713) |
| 4 | C.5 | Drag turns only past the 48dp gap; a fling never turns; a drag continues from the zoomed image's edge into the next page; 48dp gap (page background colour) between pages when 显示页面间隔 is on | Native paging scroll view: velocity flicks turn and slide (IRV:2083-2099). While a page is zoomed the outer pager is **disabled**, so a swipe cannot leave a zoomed page (IRV:794-795, 2098). No horizontal page gap (LazyHStack spacing 0, IRV:2084) | Swipe feel, zoomed reading and gap differ |
| 5 | B.3 | Header (battery, `N/M`, clock) always visible, independent of the panel | Header shown **only while chrome is hidden** (IRV:264-266); progress as `N / M` in a black capsule; battery is an SF symbol with no low-battery red (IRV:1835-1889) | Clock/battery/progress disappear whenever chrome is up; format and colours differ |
| 6 | D.2, D.3 | Double tap cycles 1:1 / fit width / fit height / 2x max, absolute 0.1x-10x; pinch below fit allowed | Double tap toggles base <-> 2.5x of base; pinch 1x-5x of base, never below the base scale (ZIV:91-92, 248-268) | Zoom stops and range differ; 原始尺寸-style 1:1 stop missing |
| 7 | C.6 | Side zones scroll by one screen; zoom 1x-2x; gap 28dp; placeholder >= 256dp | Side **taps** jump by whole page to the next page top (IRV:1229-1236, 1460-1471; RVM:278-283); keys and volume scroll by one screen (IRV:660-670; RVMS:50-66). Zoom 1x-3x, double tap 1x <-> 2x (IRV:1239-1244, 1279-1286). Gap 8pt (IRV:151-153). Placeholder 1.4 x width (IRV:1293) | Long-strip reading differs for taps; zoom ceiling and gap differ |
| 8 | C.3, C.4 | 开页位置 default 右上角 (1); 显示页面间隔 default on | `start_position` not registered: default 0 = 左上 (AS:417-420, 748-778; RLP:36-40). `show_page_interval` default **off**, and the key differs from Android's `gallery_show_page_interval` (AS:485-488) | Defaults differ; affects 原始尺寸 / 匹配宽度 / zoomed pages on first open |
| 9 | G | Dialog "菜单", 15 rows, applies on **OK** | Sheet "阅读设置" with "完成", applies **live** (IRV:1893-2048). Labels differ: 缩放模式 / 原始大小 / 适应宽度 / 适应高度 / 适应屏幕 (RLP:16-24) vs 页面缩放 / 原始尺寸 / 匹配宽度 / 匹配长度 / 匹配屏幕; 起始位置 / 左上 … 居中 (RLP:42-50) vs 开页位置 / 左上角 … 中心; 从左到右 (RVM:50-56) vs 从左至右; 屏幕方向 has 3 options 跟随系统 / 锁定竖屏 / 锁定横屏 (IRV:1951-1962), no 自动旋转; 全屏模式 / 页面间距 / 自定义亮度 / 反转音量键方向 wording; 自动翻页 is a labelled slider 1-15 s (SettingsView.swift:2205-2230; AS:496-516) vs unlabelled 0-15; extra 护眼滤镜 section (IRV:1964-1985). Row order differs | Port needs Android order, labels and OK-to-apply, or an explicit decision to keep live apply |
| 10 | B.6, G row 1 | 屏幕方向 applies to the reader Activity only; fullscreen shows system bars together with the seek panel | Rotation lock applies to the **whole app** (AppDelegate.swift:47-53; ehviewer_appleApp.swift:154; SRB:8-16, 76-99). Status bar and home indicator stay hidden for the whole session when 全屏 is on; they never come back with the chrome (IRV:301-302) | Scope of rotation lock; system bars do not follow chrome |
| 11 | B.7 | 0-200: <= 100 dims with a black mask at minimum backlight, > 100 raises backlight | 0-100 slider sets `UIScreen.brightness` directly (IRV:2015-2024; RBO:29-35) | Same key `screen_lightness`, different scale and meaning; default 50 is much brighter on iOS |
| 12 | E.2, E.3 | Placeholder: large page number + teal ring (percent when known); failed page: number + red text, tap text to retry; failed pages re-requested when rebound | White ring with `%` text, no page number; failed page: black box `第 N 页` + message + `重新加载` button (IRV:1001-1092). Auto-retries 5 times with backoff, shows `重试 n/5`, then `加载超时，请点击重试` (RVM:1905-1934) | Visuals differ; iOS adds visible auto-retry |
| 13 | E.1 | Count unknown: ring; error: red text, no retry; empty: `空` | Ring, then `无法加载画廊` + `重试` button (IRV:229-244) | iOS adds retry; empty/error text differs |
| 14 | D.4 | Long press on any bound page (loading or failed too); dialog `第 N 页`: 刷新 / 分享 / 保存 / 保存到 … | Long press only on a **loaded** image of the current page (ZIV:128-135, 271-280; IRV:991-993, 1397); confirmation dialog `第 N 页`: 刷新本页 / 分享 / 保存到相册 / 存储到文件 / 取消 (IRV:456-463, 1335-1359). Vertical mode uses a context menu (IRV:1318-1320). Save goes to Photos with toasts `已保存到相册` etc. (ReaderPageExport.swift:155-162) | Labels differ; no menu on loading/failed pages; 保存 target is Photos (platform substitute for the app image folder) |
| 15 | B.4 | Slider labels `current` / `total`, swapped and reversed in RTL; commit on release | Same behaviour (IRV:1715-1734, 1763-1811; TabletReaderSeekSlider.swift) inside the glass card; label shows the dragged page while seeking (IRV:571-574) | Matches in behaviour; container differs (see 1) |
| 16 | D.6 | Auto button above the panel; first turn after t, then every 2t; stops at the end | Toggle 自动 in the bottom card (IRV:1749-1751); same t / 2t timing (IRV:769-784); stops at the end (IRV:724-728); steps by spread in double-page mode | Control placement only |
| 17 | D.5 | Volume: up = previous, down = next; 反转 only flips in RTL. Space / centre / Menu open 菜单 | Volume via `MPVolumeView`; reverse flips in **every** mode (RVO:80-90). Space and Return = **next page**; Escape closes; Home / End jump (KCC:94-107; IRV:704-716). No mouse-wheel paging on iOS (wheel routing is macOS-only, ReaderArtworkWheelRouting.swift:1) | Space meaning and reverse scope differ |
| 18 | J | System Back only | Back chevron in the top bar (IRV:1642-1650), left-edge drag dismiss (IRV:565; ReaderInteractiveBack.swift:8-62), Escape / accessibility escape (IRV:564) | iOS-only; acceptable platform additions |
| 19 | A.2 | Reader writes no history; history has no read entry | Reader records history on every successful open (IRV:341-349) and on close (IRV:695); online History rows have a play button and local rows open on tap, both straight into the reader (HistoryView.swift:313, 395-398, 427-430) | Direct read from a list adds a History row on iOS only |
| 20 | B.8 | Two-step guide: zone lines + labels, then `长按打开页面菜单`; tap anywhere; `guide_gallery` | One-step overlay after 0.5 s with zone lines, `中央上方：阅读设置`, `点按屏幕中央：显示工具栏`, `双击: 放大/复原`, motion hint and `我知道了` (IRV:644-651, 1475-1613); key `reader_tutorial_shown` | No long-press step; labels differ; different key |
| 21 | B.2 | Background #323232 (light/dark themes), black (Black theme); teal ring | Always pure black (IRV:593-595); white ring | Colour only |
| 22 | I | `SpiderInfo` per gallery in cache and the download folder; max of both | `UserDefaults` key `reading_progress_<gid>`, saved on every page change (RPS:14-21, 67; RVM:286); explicit page > saved > 0 (RPS:59-65) | Same behaviour for the user; storage not shared with download folders |
| 23 | E.4 | Preload `preload_image` pages forward | One page back + min(`preload_image`, device budget 4-10) forward (RVM:2110-2129) | Minor |

## 2. Per-section summary

| Spec section | iOS status | Gap rows |
|---|---|---|
| A Opening | Detail 阅读 (resume) GalleryDetailView.swift:861-865, 868-876; detail preview (page) :1214-1217; previews scene (page) GalleryPreviewsView.swift:285-290; list long-press 阅读 MainTabView.swift:261-266; downloads row DownloadsView.swift:1589-1592; History play button / local row HistoryView.swift:313, 395-398, 427-430. Arguments `ReaderLaunch` gid / token / pages / previewSet / position (RL:18-53). No external archive VIEW entry, no ACTION_DIR | 19 |
| B Chrome | Different model | 1, 5, 10, 15, 16, 20, 21 |
| C Modes | Directions, scale modes, start positions exist with same raw values (RVM:26-34; RLP:5-51). Placement math matches Android, including centring smaller pages (ReaderArtworkPlacement.swift:12-52) | 3, 4, 7, 8 |
| D Gestures | Side zones and direction mapping match (IRV:1460-1471) | 2, 6, 14, 17 |
| E Loading | Per-page states exist, different visuals | 12, 13, 23 |
| F Go-to | Android has none; iOS adds the page grid sheet (IRV:465-476, 1670-1675; ReaderPageGrid.swift) | iOS-only |
| G Settings | Sheet, different labels and options | 9, 11 |
| I Progress | Behaviour equivalent | 22 |
| J Back | Extra iOS paths | 18 |
| K Tablet | Spreads | 3 |

## 3. iOS-only additions with no Android counterpart

| Addition | Where |
|---|---|
| Top bar: back button, gallery title, page grid button, gear button | IRV:1637-1700 |
| Bottom mode blocks 双页 / direction toggle (`左→右` / `右→左` / `上→下`) / 自动 | IRV:1736-1754; RGG:9-15 |
| Double-page spreads (auto in wide landscape, manual toggle) | RVM:600-760 |
| Page grid sheet "页面目录" | IRV:465-476; ReaderPageGrid.swift |
| Colour filter 护眼滤镜 (ARGB overlay, default 0x20000000) | IRV:556-587, 1964-1985; AS:518-529 |
| Chrome hides on a forward page turn | IRV:731-733; RVM:299 |
| Visible auto-retry (5 attempts, `重试 n/5`) and loading percent text | RVM:1905-1934; IRV:1028-1049 |
| Left-edge drag to close, Escape, Home / End keys, Return = next | IRV:564-565; KCC:94-107 |
| Reader writes reading history; History play button | IRV:341-349, 695; HistoryView.swift:395-398 |
| VoiceOver page actions (`第 N 页操作`) and scroll actions | IRV:844-850, 939-947, 1372-1374 |
| Gallery-level retry button `无法加载画廊` / `重试` | IRV:229-244 |

Android-only items with no iOS counterpart: 自动旋转 (sensor rotation; iOS cannot override the system rotation lock), 刷新率 (ProMotion is automatic), GL fallback page (not needed), external archive VIEW intents.
