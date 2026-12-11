# EhViewer Android Settings screens: UI specification

Source: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7` (EhViewer, classic Java + XML).
Paths below are relative to `app/src/main/`. Line numbers refer to those files.
Only zh-CN was resolved. Strings are taken from `res/values-zh-rCN/strings.xml` first, then `res/values/strings.xml`.

Alias table (used in every citation):

| Alias | Meaning |
|---|---|
| `zh:N` | `res/values-zh-rCN/strings.xml` line N |
| `base:N` | `res/values/strings.xml` line N (string has no zh override) |
| `arr:N` | `res/values/arrays.xml` line N (arrays have no zh override; `res/values-zh-rCN/arrays.xml` holds only `tag_translation_metadata`, line 20) |
| `eh.xml` | `res/xml/eh_settings.xml` |
| `read.xml` | `res/xml/read_settings.xml` |
| `dl.xml` | `res/xml/download_settings.xml` |
| `priv.xml` | `res/xml/privacy_settings.xml` |
| `adv.xml` | `res/xml/advanced_settings.xml` |
| `about.xml` | `res/xml/about_settings.xml` |
| `hdr.xml` | `res/xml/settings_headers.xml` |
| `Frag/` | `java/com/hippo/ehviewer/ui/fragment/` |
| `Pref/` | `java/com/hippo/preference/` |
| `EhPref/` | `java/com/hippo/ehviewer/preference/` |
| `S.java` | `java/com/hippo/ehviewer/Settings.java` |

Key facts:
- Settings is a separate Activity (`SettingsActivity`), not a scene. It hosts one `FrameLayout` and swaps `PreferenceFragmentCompat`s inside it.
- The first screen is a plain list of six rows (a "headers" list). Each row opens one settings page.
- There is no two-pane layout. There is no tablet-specific Settings code or layout.
- Pages have no category headers. Rows are separated by dividers only.
- Every list preference uses one dialog style: a single-choice `AlertDialog` that closes on tap.

---

## 1. Entry, navigation and chrome

### 1.1 How Settings opens

| Fact | Detail | Cite |
|---|---|---|
| Entry point | Left drawer item "设置" (`nav_settings`), the last visible item, icon `v_settings_black_x24` | `res/menu/nav_drawer_main.xml:62-65` |
| Drawer title | `settings` = "设置" | `zh:34` |
| Action | Starts `SettingsActivity` with `startActivityForResult`, then closes the drawers | `java/com/hippo/ehviewer/ui/MainActivity.java:923-926, 932-934` |
| Activity declaration | `configChanges="screenSize|uiMode"`, theme `AppTheme.Settings` | `AndroidManifest.xml:182-185` |
| Result handling | On `RESULT_OK` the main activity refreshes the top scene | `MainActivity.java:942-947` |
| Result source | Changing gallery site, list mode, detail size, thumb size, show comment, and Advanced "import data" call `setResult(RESULT_OK)` | `Frag/EhFragment.java:84-95, 112-114`, `Frag/AdvancedFragment.java:100-103` |

### 1.2 First screen: the headers list

- `SettingsActivity.onCreate` sets `activity_settings` and, on first create, replaces `R.id.settings` with `SettingsHeaders` (`ui/SettingsActivity.java:71-78`).
- `activity_settings.xml` is one `FrameLayout` (`@+id/settings`) inside another `FrameLayout`. Nothing else (`res/layout/activity_settings.xml:2-16`).
- `SettingsHeaders` is a `PreferenceFragmentCompat` loading `hdr.xml` (`Frag/SettingsHeaders.java:24-26`).
- Toolbar: the window action bar of the theme, not a custom Toolbar. `SettingsActivity` never calls `setSupportActionBar`; it only configures the existing one (`SettingsActivity.java:59-64`). The theme chain is `AppTheme.Settings` > `AppTheme` > `BaseTheme` (Material Components Light) (`res/values/themes.xml:21, 237-244`). The action bar background is `?attr/toolbarColor` (`res/values/styles.xml:19-21`), which is `@color/colorPrimary` in the light theme (`themes.xml:36`).
- Dark and black variants: `AppTheme.Settings.Dark` and `AppTheme.Settings.Black`, picked from `Settings.THEME_*` (`SettingsActivity.java:41-52`, `themes.xml:246-248`).
- Title: "设置" (`zh:34`), set in `setActionBarUpIndicator` (`SettingsActivity.java:63`).
- Navigation icon: back arrow `v_arrow_left_dark_x24`, set as the up indicator. Home-as-up and home button are enabled (`SettingsActivity.java:55-62, 72`).
- Tapping the arrow calls the back dispatcher (`SettingsActivity.java:81-90`). It acts as the system Back.
- No menu items, no search, no overflow menu: **not found**.

### 1.3 The six rows (in order)

All six are `BasePreference` rows: icon, title, no summary, no switch (`hdr.xml:20-54`).
`BasePreference` sets a minimum row height of `200` (pixels, because `setMinimumHeight` takes px) on each bound row (`Frag/BasePreference.java:28-32`).
Rows 2 to 6 have `allowDividerAbove="true"` (`hdr.xml:29, 35, 41, 47, 53`). Row 1 does not (`hdr.xml:20-24`).

| # | Title (zh) | zh line | Icon | Opens fragment | Cite |
|---|---|---|---|---|---|
| 1 | EH | `zh:491` | `v_sad_panda_primary_x24` | `EhFragment` | `hdr.xml:20-24` |
| 2 | 阅读 | `zh:553` | `v_book_open_primary_x24` | `ReadFragment` | `hdr.xml:26-30` |
| 3 | 下载 | `zh:596` | `v_download_primary_x24` | `DownloadFragment` | `hdr.xml:32-36` |
| 4 | 隐私 | `zh:843` | `v_sec_primary_x24` | `PrivacyFragment` | `hdr.xml:38-42` |
| 5 | 高级 | `zh:635` | `v_adb_primary_x24` | `AdvancedFragment` | `hdr.xml:44-48` |
| 6 | 更新与支持 | `zh:673` | `v_info_primary_x24` | `AboutFragment` | `hdr.xml:50-54` |

String keys: `settings_eh`, `settings_read`, `settings_download`, `settings_privacy`, `settings_advanced`, `settings_about`.

### 1.4 How a sub-page opens and goes back

- Each row has `app:fragment="..."` (`hdr.xml:24, 30, 36, 42, 48, 54`).
- On tap, `SettingsHeaders.onPreferenceTreeClick` sets the action bar title to the row title, then calls `super` (`Frag/SettingsHeaders.java:39-52`).
- The fragment swap itself is the default `PreferenceFragmentCompat` behavior. `SettingsActivity` does not implement a start-fragment callback (`SettingsActivity.java:37`). So the fragment is replaced in the parent container and added to the back stack. This is androidx library behavior, not visible in this repo. Treat as inferred.
- The sub-page title is therefore the row title: EH, 阅读, 下载, 隐私, 高级, 更新与支持.
- Back (system Back or the toolbar arrow) pops the sub-page back to the headers list. On the headers list, Back finishes the activity and returns to the drawer scene stack. (Inferred from the dispatcher call, `SettingsActivity.java:85`.)
- Title reset: when a sub-page view is destroyed, `BasePreferenceFragmentCompat.onDestroyView` sets the title back to "设置" (`Frag/BasePreferenceFragmentCompat.java:38-47`).
- Sub-pages call `setIconSpaceReserved(false)` on every preference, so no empty icon gutter appears (`BasePreferenceFragmentCompat.java:22-36`). The headers list does not extend this class, so its icons show (`SettingsHeaders.java:17`).
- No transition animation is configured: **not found**.

### 1.5 Phone vs tablet

- One layout only. There is no `layout-sw600dp` or two-pane master-detail for Settings. `res/layout/activity_settings.xml` is the only Settings layout, and `res/layout-land` holds only `activity_set_security.xml` (listing of `res/layout-land`).
- `SettingsActivity` has no tablet branch (`SettingsActivity.java:37-121`).
- The only size-dependent resource that affects Settings is `preference_widget_width`, used as the minimum width of the left gutter in the seek bar row (`res/layout/preference_widget_seekbar.xml:47-54`).

| Qualifier | `preference_widget_width` | Cite |
|---|---|---|
| default | 48dp | `res/values/dimens.xml:140` |
| `large` | 56dp | `res/values-large/dimens.xml:21` |
| `land` | 72dp | `res/values-land/dimens.xml:21` |
| `sw720dp-w1280dp` | 64dp | `res/values-sw720dp-w1280dp/dimens.xml:21` |

- `values-sw600dp`, `values-sw720dp` and `values-sw720dp-land` exist, but no preference dimension was found in them (grep of the `dimens.xml` files).
- Content is not width-capped. The list fills the screen on tablets: **not found** (no max-width constraint anywhere in the Settings layout).

### 1.6 Row and widget styling

- Rows use the androidx default `PreferenceFragmentCompat` row layout. Default theme preference styles were not overridden: **not found** (`styles.xml` and `themes.xml` have no `preferenceTheme` item).
- Divider: most rows set `app:allowDividerAbove="true"` (in each XML). Rows without it sit directly under the previous row, forming visual groups.
- Switch rows use `SwitchPreference` with a `SwitchCompat` widget, `padding=16dp`, not focusable (`res/layout/preference_widget_fixed_switch.xml:20-27`, `Pref/SwitchPreference.java:67-71`). The switch is at the trailing edge. Tapping the whole row toggles.
- Switch rows with `summaryOn` and `summaryOff` show a different summary per state (`dl.xml:30-31`).
- Seek bar rows use `preference_widget_seekbar`: title, optional summary, then a full-width `SeekBar` under it. Row padding left is 8dp (`preference_item_padding_side`, `dimens.xml:141`). The row has no value label (`res/layout/preference_widget_seekbar.xml:28-62`).

---

## 2. Dialog and picker styles

### 2.1 List preference (single choice)

All pickers are `com.hippo.preference.ListPreference` (`Pref/ListPreference.java:34`). Behavior:

- Tap opens an `AlertDialog` built from `androidx.appcompat.app.AlertDialog.Builder` (`Pref/DialogPreference.java:246-276`).
- Title: the preference title (`DialogPreference.java:82-86, 252`).
- Body: a single-choice radio list, current value pre-selected (`Pref/ListPreference.java:241-253`).
- Buttons: only a negative "取消" button. `setNegativeButtonText(android.R.string.cancel)` (`ListPreference.java:59`). No OK button.
- Tapping a row commits the value and dismisses at once (`ListPreference.java:251-262`).
- Summary: shows the selected entry when the XML summary is `%s` (`ListPreference.java:160-168`).
- Dialog theme is the activity theme default AlertDialog (Material Components). No custom `alertDialogTheme` was found: **not found** (`themes.xml`, `styles.xml`).
- Values are stored as strings. Entries and values come from the arrays in section 8.

### 2.2 Message dialogs (`MessagePreference`)

- Tap opens an `AlertDialog` with title = row title, a message, and an OK button (`android.R.string.ok`). The negative button is removed (`Pref/MessagePreference.java`, `onPrepareDialogBuilder`: `setMessage`, `setPositiveButton(ok)`, `setNegativeButton(null, null)`).
- Message may be HTML (`dialogMessageHtml`) and linkified (`dialogMessageLinkify`, link movement method set on the message view).
- Used by: sign out, identity cookie, about analytics, clear download path cache (and subclasses).

### 2.3 Other dialogs

| Dialog | Where | Content | Cite |
|---|---|---|---|
| Sign out | EH page | Message "天哪，我的老伙计，你要退出登录吗？我是说，你真的要退出登录吗？" (`zh:494`). Positive "是的，我是说，真的" (`zh:495`). No negative button | `EhPref/SignOutPreference.kt` (`init`, `onPrepareDialogBuilder`) |
| Identity cookie | EH page | Logged in: HTML "身份 Cookie 可用于登录该账号。**注意数据安全**" plus the three cookie lines (`zh:501`). Positive "复制" copies and toasts "已复制到剪切板" (`zh:503`, `zh:296`). Logged out: message "未登录" (`zh:502`), OK only | `EhPref/IdentityCookiePreference.java` (`init`, `onPrepareDialogBuilder`) |
| About analytics | Privacy page | HTML message `analytics_explain` (`zh:122`), OK only | `priv.xml:23-29` |
| Proxy | Advanced page | Custom view `preference_dialog_proxy`: a type spinner (`proxy_types`), a "主机或 IP" field, a "端口" field, OK and Cancel. Errors "文本为空" and "无效的端口" | `EhPref/ProxyPreference.java`, `res/layout/preference_dialog_proxy.xml:28-56`, `arr:384-389`, `zh:58, 756-759, 761` |
| Clear download path cache | Advanced page | No title; message "清除画廊下载路径缓存？" (`zh:646`) | `EhPref/ClearDownloadPathCachePreference.java:44-53` |
| Task progress (restore, export, clean redundancy) | Download, Advanced pages | Not cancelable. A spinner, "请稍候" (`zh:751`) and a horizontal progress bar. No title, no buttons. Closes when the task ends | `EhPref/TaskPreference.java:55-61, 76-85`, `res/layout/preference_dialog_task.xml:34-50` |
| Clean invalid downloads | Download page | `AlertDialog`, title = row title, message "确定清空无效的下载项？" (`base:46`), OK and Cancel | `Frag/DownloadFragment.java:170-175` |
| Pick download location | Download page | See section 4, row 1 | `DownloadFragment.java:150-202` |

The restore-from-folder task uses a horizontal `ProgressDialog` titled with the row title (`EhPref/RestoreDownloadPreference.kt:101-106`). Import of a download list uses the same style (`DownloadFragment.java:369-374`).

---

## 3. Page 1: EH (`EhFragment`)

Source: `eh.xml`, `Frag/EhFragment.java`. Title "EH" (`zh:491`). No category headers.
Rows in order. "Div" means `allowDividerAbove="true"`.

| # | Key | Title (zh) | Summary (zh) | Type | Default (XML) | Tap action / notes | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `sign_out` | 退出登录 (`zh:492`) | 退出登录后重启应用以便再次登录 (`zh:493`) | Message dialog | n/a | Sign-out confirm dialog (section 2.3). On confirm: sign out, toast "正在为您自动重启，请稍候" (`zh:980`), wait 1500 ms, restart via `SplashActivity` | `eh.xml:20-24` |
| 2 | `identity_cookie` | 身份 Cookie (`zh:497`) | 可用于登录 (`zh:498`) | Message dialog | n/a | Cookie dialog (section 2.3) | `eh.xml:26-30` |
| 3 | `gallery_site` | 画廊站点 (`zh:513`) | `%s` (current entry) | List | `1` | Entries: e-hentai, exhentai. Sets result OK | `eh.xml:38-45`, `EhFragment.java:84-86` |
| 4 | `u_config` | EHentai 设置 (`zh:504`) | EHentai 网站上的设置 (`zh:505`) | Sign-in-required activity row | n/a | Opens `UConfigActivity` if logged in | `eh.xml:47-52` |
| 5 | `my_tags` | 我的标签 (`zh:506`) | EHentai 网站上的我的标签 (`zh:507`) | Sign-in-required activity row | n/a | Opens `MyTagsActivity` if logged in | `eh.xml:54-59` |
| 6 | `theme` | 主题 (`zh:508`) | `%s` | List | `0` | Entries 亮色, 暗色, 黑色. On change the app is recreated | `eh.xml:61-68`, `EhFragment.java:78-80` |
| 7 | `theme_auto_switch` | 深色跟随系统 (`zh:981`) | none | Switch | `false` | On enable: sets theme to dark or light from the system night mode, then recreates the app | `eh.xml:70-73`, `EhFragment.java:115-122` |
| 8 | `apply_nav_bar_theme_color` | 导航栏应用主题配色 (`zh:512`) | none | Switch | `false` | Recreates the app on change | `eh.xml:75-78`, `EhFragment.java:81-83` |
| 9 | `system_theme` | 系统主题 (`zh:982`) | XML placeholder "未知" (`eh.xml:83`); runtime text below | Plain row, read-only | n/a | No click action | `eh.xml:80-83`, `EhFragment.java:52-56, 127-143` |
| 10 | `launch_page` | 启动页 (`zh:514`) | `%s` | List | `0` | Entries 主页, 订阅, 热门 | `eh.xml:85-92` |
| 11 | `list_mode` | 列表模式 (`zh:515`) | `%s` | List | `0` | Entries 详情, 缩略图. Sets result OK | `eh.xml:94-101`, `EhFragment.java:87-89` |
| 12 | `show_read_progress` | 显示阅读进度 (`zh:518`) | 在详情列表模式下显示每个画廊的阅读进度 (`zh:519`) | Switch | `true` | none | `eh.xml:103-107` |
| 13 | `detail_size` | 详情大小 (`zh:520`) | `%s` | List | `0` | Entries 长, 短. Sets result OK | `eh.xml:109-116`, `EhFragment.java:90-92` |
| 14 | `thumb_size` | 缩略图大小 (`zh:523`) | `%s` | List | `1` | Entries 大, 中, 小. Sets result OK | `eh.xml:118-125`, `EhFragment.java:93-95` |
| 15 | `history_info_size` | 历史记录数量 (`zh:959`) | `%s` | List | `100` | Entries 100, 500, 1000, 5000, 10000, 20000. Values below 100 are clamped to 100 and stored in `EhDB.MAX_HISTORY_COUNT` | `eh.xml:127-134`, `EhFragment.java:101-111` |
| 16 | `thumb_resolution` | 缩略图分辨率 (`zh:527`) | "%s，指定分辨率可能使获取缩略图失败" (`zh:528`) | List | `0` | Entries 自动, 250x, 300x | `eh.xml:136-143` |
| 17 | `fix_thumb_url` | 修正缩略图链接 (`zh:530`) | none | Switch | `false` | none | `eh.xml:145-148` |
| 18 | `show_jpn_title` | 显示日文标题 (`zh:537`) | 需同时在 EHentai 网站设置中启用 Japanese Title (`zh:542`) | Switch | `false` | none | `eh.xml:150-154` |
| 19 | `show_gallery_pages` | 显示画廊页数 (`zh:543`) | 在画廊列表中显示页数 (`zh:544`) | Switch | `false` | none | `eh.xml:156-160` |
| 20 | `show_tag_translations` | 显示标签翻译 (`zh:545`) | 显示翻译后的标签而非原始文字（需花费时间来下载数据文件） (`zh:546`) | Switch | `true` | When turned on, downloads the tag database. Row is removed when `EhTagDatabase.isPossible` is false | `eh.xml:162-166`, `EhFragment.java:69-72, 96-100` |
| 21 | `tag_translations_source` | 补充翻译（由 EhTagTranslator 提供） (`zh:547`) | the URL `https://github.com/Mapaler/EhTagTranslator/wiki` (`zh:548`; `UrlPreference` shows its URL as summary) | URL row | n/a | Opens the URL via `UrlOpener`. Removed together with row 20 | `eh.xml:168-172`, `Pref/UrlPreference.java:44-56` |
| 22 | `filter` | 屏蔽画廊 (`zh:549`) | 根据标题、上传者、标签屏蔽画廊 (`zh:550`) | Activity row | n/a | Opens `FilterActivity` | `eh.xml:174-179` |
| 23 | `show_gallery_comment` | 显示画廊评论 (`zh:538`) | none | Switch | `true` | Sets result OK | `eh.xml:181-184`, `EhFragment.java:112-114` |
| 24 | `show_gallery_rating` | 显示画廊评分 (`zh:539`) | none | Switch | `true` | none | `eh.xml:186-189` |
| 25 | `blickList` (sic) | 评论黑名单 (`zh:709`) | 根据账号名称屏蔽他人评论 (`zh:710`) | Activity row | n/a | Opens `BlackListActivity` | `eh.xml:191-196` |
| 26 | `show_eh_events` | 显示E站事件 (`zh:540`) | none | Switch | `true` | Effective value is also gated by login (`S.java:1452`) | `eh.xml:198-201` |
| 27 | `show_eh_limits` | 显示E站配额 (`zh:541`) | none | Switch | `true` | Effective value is also gated by login (`S.java:1464`) | `eh.xml:203-206` |
| 28 | `cellular_network_warning` | 移动网络警告 (`zh:551`) | none | Switch | `false` | none | `eh.xml:208-211` |

Notes:
- `allowDividerAbove` is set on rows 1, 2, 3, 4, 5, 6, 10, 11, 13, 14, 15, 16, 21, 22, 25 (`eh.xml:24, 30, 43, 52, 59, 66, 90, 99, 114, 123, 132, 141, 171, 179, 196`). Rows 7, 8, 9, 12, 17, 18, 19, 20, 23, 24, 26, 27, 28 have none and sit under the row above.
- Row 9 summary at runtime on Android 10 and later: "深色" when the system is dark, "浅色" when light, "不可用" otherwise. Below Android 10 always "不可用". These are literals in code, not resources (`EhFragment.java:133, 135, 138, 141`).
- A commented-out switch `lock_cookie_igneous` exists (`eh.xml:32-36`; strings `zh:499-500` are commented out). It is not shown.
- "Sign-in-required" means: the row opens its activity only if the cookie store holds `ipb_member_id` or `ipb_pass_hash` for e-hentai or exhentai. Otherwise a Snackbar (3000 ms) shows "请先登陆" (`zh:100`) on the row (`EhPref/SignInRequiredActivityPreference.java:onClick`).
- Activity rows (`ActivityPreference`) start the target with `FLAG_ACTIVITY_NEW_TASK`. If it fails, a toast `error_cant_find_activity` shows (`Pref/ActivityPreference.java:onClick`). The contents of `FilterActivity`, `MyTagsActivity`, `UConfigActivity`, `BlackListActivity` are separate screens and are not specified here: **not found** in this pass.

---

## 4. Page 3: Download (`DownloadFragment`)

Note: this is the third page in the app. The headers order is EH, 阅读, 下载, 隐私, 高级, 更新与支持. Read (page 2) is in section 5.

Source: `dl.xml`, `Frag/DownloadFragment.java`. Title "下载" (`zh:596`). No category headers.

| # | Key | Title (zh) | Summary (zh) | Type | Default (XML) | Tap action / notes | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `download_location` | 下载路径 (`zh:597`) | Current location URI, or "无效的下载路径" (`zh:598`) | Plain row with click handler | n/a | Opens the picker flow below | `dl.xml:20-24`, `DownloadFragment.java:139-148, 153-162` |
| 2 | `media_scan` | 允许媒体扫描 (`zh:619`) | Off: 大多数图库应用将不会显示下载目录中的图片 (`zh:621`). On: 请避免他人翻看你的图库应用 (`zh:620`) | Switch | `false` | On adds/removes the `.nomedia` file in the download folder (on = remove, off = ensure) | `dl.xml:26-31`, `DownloadFragment.java:320-329` |
| 3 | `download_thread` | 下载线程数 (`zh:604`) | 最多同时下载 %s 张图片 (`zh:605`), filled with the stored thread count | List | `3` | Entries 1, 3, 5, 7 | `dl.xml:34-42`, `arr:174-186`, `DownloadFragment.java:91-93` |
| 4 | `preload_image` | 预载图片 (`zh:606`) | 向后预载 %s 张图片 (`zh:607`) | List | `5` | Entries 3, 5, 7, 11, 13, 17 | `dl.xml:44-52`, `arr:188-204`, `DownloadFragment.java:101-103` |
| 5 | `download_list_pagination` | 列表分页 (`zh:612`) | 在列表长度大于500时分页功能才会生效 (`zh:613`) | Switch | `true` | none | `dl.xml:54-58` |
| 6 | `image_size` | 图片分辨率 (`zh:608`) | "%s，大于 1280x 的分辨率可能不好使" (`zh:609`); `%s` is the raw stored value | List | `a` | Entries 自动, 780x, 1280x, 1600x, 2400x. Stores via `Settings.putImageResolution` | `dl.xml:61-69`, `arr:206-222`, `DownloadFragment.java:94-96, 330-334` |
| 7 | `download_origin_image` | 下载原图 (`zh:611`) | 这很危险！勾选此项会导致下载配额与GP迅速流失 (`zh:614`) | Switch | `false` | none | `dl.xml:71-75` |
| 8 | `download_timeout` | 下载超时时间 (`zh:972`) | "%s 秒，下载一张图片的最大可用时长。" (`zh:974`); `%s` is "无上限" (`zh:973`) when 0, else the number | List | `0` | Entries 无上限, 10, 30, 50, 100, 200, 300 (seconds) | `dl.xml:78-86`, `arr:134-152`, `DownloadFragment.java:97-100, 335-340` |
| 9 | `download_order_asc` | 正序下载 (`zh:615`) | 下载全部画廊时正序下载 (`zh:616`) | Switch | `true` | none | `dl.xml:88-92` |
| 10 | `sync_download_while_reading` | 观看时同步下载 (`zh:617`) | 在浏览未下载画廊时，自动将浏览到的图片保存到下载目录 (`zh:618`) | Switch | `false` | none | `dl.xml:94-100` |
| 11 | `restore_download_items` | 恢复下载项 (`zh:622`) | 恢复下载目录里的所有下载项 (`zh:623`) | Task row | n/a | Starts a scan of the download folder. Progress dialog. Results: "恢复失败" (`zh:626`), "未找到可恢复下载项" (`zh:625`), "成功恢复 %d 项" (`zh:627`) | `dl.xml:102-107`, `EhPref/RestoreDownloadPreference.kt:250-290` |
| 12 | `clean_redundancy` | 清理下载冗余 (`zh:628`) | 清理下载目录中不在下载列表里的图片文件 (`zh:629`) | Task row | n/a | Progress dialog, then toast "未发现冗余" (`zh:630`) or "完成冗余清理，共清理 %d 项" (`zh:631`) | `dl.xml:109-114`, `EhPref/CleanRedundancyPreference.java:116-119` |
| 13 | `clean_invalid_download` | 清空无效的下载项 (`zh:633`) | 清空任何无效的下载项，尤其是下载未完整的下载项，不会清空已完成的下载项 (`zh:632`) | Plain row with click handler | n/a | Confirm dialog (section 2.3), then runs the clean task | `dl.xml:116-121`, `DownloadFragment.java:169-176` |

Download location flow (`DownloadFragment.java:153-162, 181-221`):
- Android below KitKat: opens `DirPickerActivity` directly.
- KitKat: dialog with message `settings_download_pick_dir_kk` (`zh:600`) and one button "继续" (`zh:603`) that opens `DirPickerActivity`.
- Lollipop and later (the normal case): dialog with message "Lollipop 提供了新的写入外置 SD 卡的 API。如果您想把下载路径设置到外置 SD 卡上，点击“文档”按钮" (`zh:601`). Positive "继续" (`zh:603`) opens `DirPickerActivity`. Neutral "文档" (`zh:602`) opens the system document tree picker (`ACTION_OPEN_DOCUMENT_TREE`). No title, no negative button.
- After a pick, the location is saved and the summary shows the URI string (`DownloadFragment.java:274-304`).

Hidden code paths: keys `export_download_items` and `import_download_items` have handlers (`DownloadFragment.java:66-67, 82-83, 163-168`) but are not in `dl.xml`. They are not shown on screen.

Divider notes: `allowDividerAbove` is set on rows 1, 3, 4, 6, 8, 10, 11, 12, 13 (`dl.xml:23, 39, 49, 66, 83, 99, 106, 113, 120`). Rows 2, 5, 7, 9 have none (`dl.xml:26-31, 54-58, 71-75, 88-92`).

---

## 5. Page 2: Read (`ReadFragment`)

Source: `read.xml`, `Frag/ReadFragment.java`. Title "阅读" (`zh:553`). No category headers.

| # | Key | Title (zh) | Summary | Type | Default (XML) | Dependency / notes | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `screen_rotation` | 屏幕方向 (`zh:557`) | `%s` | List | `0` | Entries 系统默认, 竖屏, 横屏, 自动旋转 | `read.xml:29-36`, `arr:224-236` |
| 2 | `reading_refresh_rate` | 刷新率 (`zh:562`) | `%s` | List | `0` | Entries 系统默认, 60 Hz, 90 Hz, 120 Hz, 屏幕最高 (values 0, 60, 90, 120, -1). Row is removed when `ReadingRefreshRate.isSupported()` is false | `read.xml:38-45`, `arr:238-252`, `ReadFragment.java:38-43` |
| 3 | `reading_direction` | 阅读方向 (`zh:568`) | `%s` | List | `1` | Entries 从左至右, 从右至左, 从上至下 | `read.xml:47-54`, `arr:264-274` |
| 4 | `page_scaling` | 页面缩放 (`zh:572`) | `%s` | List | `3` | Entries 原始尺寸, 匹配宽度, 匹配长度, 匹配屏幕, 固定缩放 | `read.xml:56-63`, `arr:276-290` |
| 5 | `start_position` | 开页位置 (`zh:578`) | `%s` | List | `1` | Entries 左上角, 右上角, 左下角, 右下角, 中心 | `read.xml:65-72`, `arr:292-306` |
| 6 | `start_transfer_time` | 自动翻页(秒) (`zh:583`) | none (no value label) | Seek bar | `2`, max `15` | Value 0 to 15 | `read.xml:74-79`, `Pref/SeekBarPreference.java:55-61` |
| 7 | `keep_screen_on` | 屏幕常亮 (`zh:585`) | none | Switch | `false` | none | `read.xml:81-84` |
| 8 | `gallery_show_clock` | 显示时钟 (`zh:586`) | none | Switch | `true` | none | `read.xml:86-89` |
| 9 | `gallery_show_progress` | 显示进度 (`zh:587`) | none | Switch | `true` | none | `read.xml:91-94` |
| 10 | `gallery_show_battery` | 显示电量 (`zh:588`) | none | Switch | `true` | none | `read.xml:96-99` |
| 11 | `gallery_show_page_interval` | 显示页面间隔 (`zh:589`) | none | Switch | `true` | none | `read.xml:101-104` |
| 12 | `volume_page` | 使用音量键翻页 (`zh:590`) | none | Switch | `false` | none | `read.xml:106-109` |
| 13 | `reverse_volume_page` | 反转音量键翻页方向 (`zh:591`) | none | Switch | `false` | Not tied to row 12 by a dependency attribute | `read.xml:111-114` |
| 14 | `reading_fullscreen` | 全屏 (`zh:592`) | none | Switch | `true` | none | `read.xml:116-119` |
| 15 | `custom_screen_lightness` | 自定义屏幕亮度 (`zh:593`) | none | Switch | `false` | Controls row 16 | `read.xml:121-124` |
| 16 | `screen_lightness` | 屏幕亮度 (`zh:594`) | none | Seek bar | `50`, max `200` | `android:dependency="custom_screen_lightness"`: disabled (seek bar disabled) when row 15 is off | `read.xml:126-131`, `SeekBarPreference.java:70` |

Notes:
- Div is set on rows 1 to 6 (`read.xml:34, 43, 52, 61, 70, 78`). Rows 7 to 16 have none.
- A commented-out list `picture_decoding_method` exists (`read.xml:20-27`; string `zh:554`). Not shown.
- `reverse_volume_page` is enabled regardless of `volume_page` (no `android:dependency`, `read.xml:111-114`).
- Seek bar rows persist on every user change through `syncProgress` (`SeekBarPreference.java:120-150`).

---

## 6. Page 4: Privacy (`PrivacyFragment`)

Source: `priv.xml`, `Frag/PrivacyFragment.java`. Title "隐私" (`zh:843`). No category headers.

| # | Key | Title (zh) | Summary | Type | Default (XML) | Notes | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `enable_analytics` | 启用数据统计 (`zh:692`) | none | Switch | `true` | On enable, calls `Analytics.start` | `priv.xml:18-21`, `PrivacyFragment.java:38-48` |
| 2 | `about_analytics` | 关于数据统计 (`zh:693`) | none | Message dialog | n/a | HTML + linkified message `analytics_explain` (`zh:122`). Div above | `priv.xml:23-29` |

Defects and gaps in the Android code:
- `PrivacyFragment.onResume` looks up the key `pattern_protection` and calls `setSummary` on it (`PrivacyFragment.java:19, 30-36`). That key is **not in `priv.xml`**, so the lookup returns null. This would throw a null pointer on resume. Strings exist for it: title "图案保护" (`zh:658`), summary "未设置图案保护" (`zh:659`) and "已设置图案保护" (`zh:660`). The lock-pattern row is not shown on screen. Whether the app crashes here was not verified at runtime.
- `settings_privacy_secure` "不允许屏幕抓取" (`zh:844`) and its summary (`zh:845`) exist, but no row uses them: **not found** in any settings XML.
- The security setup screen (`SetSecurityActivity`) is not reachable from this page in the XML: **not found**.

---

## 7. Page 5: Advanced (`AdvancedFragment`) and page 6: About (`AboutFragment`)

### 7.1 Advanced

Source: `adv.xml`, `Frag/AdvancedFragment.java`. Title "高级" (`zh:635`). No category headers.

| # | Key | Title (zh) | Summary (zh) | Type | Default (XML) | Tap action / notes | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `save_parse_error_body` | 解析失败时保存页面内容 (`zh:636`) | 页面内容可能含有隐私敏感信息 (`zh:637`) | Switch | `@bool/beta` = `false` (`res/values/bools.xml:20`) | none | `adv.xml:20-24` |
| 2 | `save_crash_log` | 应用崩溃时保存错误日志 (`zh:638`) | 错误日志可以帮助开发者修正问题 (`zh:639`) | Switch | `false` | none | `adv.xml:26-30` |
| 3 | `dump_logcat` | 导出日志 (`zh:640`) | 保存日志至外置存储器 (`zh:641`) | Plain row | n/a | Saves a logcat file; toast "已保存日志至 %s" (`zh:643`) or a failure toast | `adv.xml:32-36`, `AdvancedFragment.java:133-148` |
| 4 | `clear_download_path_cache` | 清除画廊下载路径缓存 (`zh:644`) | 画廊下载路径可能出错了，导致重新下载。清除画廊下载路径缓存可能解决这个问题。 (`zh:645`) | Message dialog | n/a | Confirm dialog (section 2.3). On confirm clears the cache | `adv.xml:38-42` |
| 5 | `clear_memory_cache` | 清理内存缓存 (`zh:647`) | 清理缩略图、画廊信息的内存缓存 (`zh:648`) | Plain row | n/a | Clears memory caches and runs GC. No dialog, no toast | `adv.xml:44-48`, `AdvancedFragment.java:127-131` |
| 6 | `read_cache_size` | 阅读缓存大小 (`zh:649`) | `%s` | List | `160` | Entries "40 MB", "80 MB", "160 MB", "320 MB", "640 MB" (literals) | `adv.xml:50-57`, `arr:308-322` |
| 7 | `app_language` | App 界面语言 (`zh:650`) | `%s` | List | `zh-CN` | Entries 系统语言（默认）, Deutsch, English, Español, Français, 日本語, 한국어, ไทย, 中文（大陆）, 中文（香港）, 中文（臺灣）. App is recreated on change | `adv.xml:59-66`, `arr:345-371`, `AdvancedFragment.java:188-195` |
| 8 | `proxy` | 代理 (`zh:651`) | `%1$s %2$s:%3$d` for HTTP/SOCKS (`zh:652`), else the type name only (`zh:653`) | Custom dialog | n/a | Proxy dialog (section 2.3). Types: 直接连接, 系统代理, HTTP, SOCKS | `adv.xml:68-71`, `EhPref/ProxyPreference.java` (`init`, `updateSummary`) |
| 9 | `built_in_hosts` | 内置e-hentai hosts.txt (`zh:654`) | 应用提供的主机到IP的映射\n可被自定义 hosts.txt 覆盖 (`zh:655`) | Switch | `true` | none | `adv.xml:73-77` |
| 10 | `built_ex_hosts` | 内置exhentai hosts.txt (`zh:720`) | 应用提供的主机到IP的映射\n可被自定义 hosts.txt 覆盖 (`zh:721`) | Switch | `true` | none | `adv.xml:79-83` |
| 11 | `custom_hosts` | 自定义 hosts.txt (`zh:656`) | 将主机名称映射到相应的IP地址\n可覆盖内置 hosts.txt (`zh:657`) | Activity row | n/a | Opens `HostsActivity` | `adv.xml:85-90` |
| 12 | `dns_over_https` | 安全 DNS（DoH） (`zh:711`) | 解决某些地区的 DNS 污染问题 (`zh:712`) | Switch | `false` | none | `adv.xml:92-96` |
| 13 | `domain_fronting` | 域名前置 (`zh:713`) | 绕过 SNI 封锁 (`zh:714`) | Switch | `true` | none | `adv.xml:98-102` |
| 14 | `export_data` | 导出数据 (`zh:661`) | 保存数据至外置存储器，例如下载列表，书签列表 (`zh:662`) | Task row | n/a | Progress dialog, then a toast with the output path or a failure toast | `adv.xml:110-114`, `EhPref/ExportDataPreference.java:50-75` |
| 15 | `import_data` | 导入数据 (`zh:665`) | 从外置存储器导入数据 (`zh:666`) | Plain row | n/a | Lists files in the external data folder in an `AlertDialog` item list (no title, no buttons). Picking one shows a progress dialog and then a toast ("导入数据成功", `zh:667`, or the error). Sets result OK. Toasts when no folder or no files | `adv.xml:116-120`, `AdvancedFragment.java:100-103, 150-186, 213-217` |
| 16 | `wifi_server` | WiFi 数据迁移 (`zh:668`) | 通过WiFi热点迁移数据 (`zh:669`) | Plain row | n/a | Opens `WiFiServerActivity` | `adv.xml:122-126`, `AdvancedFragment.java:120-125` |
| 17 | `wifi_client` | WiFi 迁移数据接收 (`zh:670`) | 接收来自WiFi热点的迁移数据 (`zh:671`) | Plain row | n/a | Opens `WiFiClientActivity` | `adv.xml:128-132`, `AdvancedFragment.java:113-118` |

Notes:
- Div is set on rows 3, 4, 5, 6, 7, 8, 11, 14, 15, 16, 17 (`adv.xml:36, 42, 48, 55, 64, 71, 90, 114, 120, 126, 132`). Rows 1, 2, 9, 10, 12, 13 have none.
- A commented-out switch `url_replace` exists (`adv.xml:104-108`; strings `zh:715-716`). Not shown.
- Key names `wifi_server` and `wifi_client` use "server" for the sender and "client" for the receiver.
- `WiFiServerActivity`, `WiFiClientActivity`, `HostsActivity` internals: **not found** in this pass.

### 7.2 About ("更新与支持")

Source: `about.xml`, `Frag/AboutFragment.java`. Title "更新与支持" (`zh:673`). No category headers.

| # | Key | Title | Summary | Type | Default | Tap action | Cite |
|---|---|---|---|---|---|---|---|
| 1 | `declaration` | EhViewer (`base:762`, not translated) | EhViewer 与 E-Hentai.org 无任何联系 (`zh:674`) | Plain row | n/a | No handler | `about.xml:20-24` |
| 2 | `author` | 作者 (`zh:675`) | `SXJ_LonelyDog <xiaojieonly@foxmail.com>` (`base:765`, `$` replaced by `@` at runtime) | Plain row | n/a | Opens an email compose to the developer, subject "About EhViewer" | `about.xml:26-29`, `AboutFragment.java:66-70, 87-89` |
| 3 | `latest_release` | 最新版本 (`zh:676`) | URL `https://github.com/xiaojieonly/Ehviewer_CN_SXJ/releases` (shown as summary) | URL row | n/a | Opens the URL | `about.xml:32-36` |
| 4 | `issue_help` | 问题帮助 (`zh:681`) | URL `https://github.com/xiaojieonly/Ehviewer_CN_SXJ/blob/BiLi_PC_Gamer/feedauthor/EhviewerIssue.md` (single line, ellipsized at end) | URL row | n/a | Opens the URL | `about.xml:38-44` |
| 5 | `license` | 开源许可 (`zh:682`) | EhViewer 的诞生离不开许多开源项目 (`zh:683`) | Activity row | n/a | Opens `LicenseActivity` | `about.xml:46-51` |
| 6 | `version` | 版本号 (`zh:694`) | The `versionName` string from the package info; "error_unknown" if lookup fails | Read-only row | n/a | No handler | `about.xml:53-55`, `EhPref/VersionPreference.java:init` |
| 7 | `check_for_updates` | 检查更新 (`zh:695`) | none | Plain row | n/a | Calls `AppUpdater.update(activity, true)` | `about.xml:57-60`, `AboutFragment.java:92-96` |
| 8 | `close_auto_updates` | 关闭自动更新 (`zh:696`) | none | Switch | `false` | none | `about.xml:62-65` |
| 9 | `donate` | 捐赠 (`zh:684`) | none | Plain row | n/a | Opens a donation `AlertDialog` (see below) | `about.xml:67-70`, `AboutFragment.java:90-91, 101-124` |

Donation dialog (`AboutFragment.java:101-124`): custom view `dialog_donate`. It shows an Alipay account text with a copy button (toast "已复制…", string `settings_about_donate_copied`), two QR images (Alipay `zhifubao`, WeChat `weixin`) each with a save button, and a guide text. The guide text and the account string are base64 literals in code (`AboutFragment.java:106, 118-120`). Save writes `zhifubao.jpg` or `weixin.png` into the external image folder; toasts for "exists" and "success" (`AboutFragment.java:126-164`). The exact layout of `dialog_donate` was not read: **not found**.

Divider notes: Div is set on rows 1 to 7 and 9 (`about.xml:24, 29, 35, 43, 51, 55, 60, 70`). Row 8 has none.

---

## 8. Entries and values (list preferences)

All in `res/values/arrays.xml`. Labels are zh, resolved from the strings cited. Values are what is stored (as strings).

| Array pair | Entries (label = value) | Lines |
|---|---|---|
| `gallery_site_*` | e-hentai = 0, exhentai = 1 (`base:63-64`, not translated) | `arr:70-78` |
| `theme_*` | 亮色 = 0 (`zh:509`), 暗色 = 1 (`zh:510`), 黑色 = 2 (`zh:511`) | `arr:48-58` |
| `launch_page_*` | 主页 = 0 (`zh:26`), 订阅 = 1 (`zh:27`), 热门 = 2 (`zh:28`) | `arr:80-90` |
| `list_mode_*` | 详情 = 0 (`zh:516`), 缩略图 = 1 (`zh:517`) | `arr:60-68` |
| `detail_size_*` | 长 = 0 (`zh:521`), 短 = 1 (`zh:522`) | `arr:92-100` |
| `thumb_size_*` | 大 = 0 (`zh:524`), 中 = 1 (`zh:525`), 小 = 2 (`zh:526`) | `arr:102-112` |
| `history_info_size_*` | 100, 500, 1000, 5000, 10000, 20000 (an "unlimited" entry is commented out) | `arr:114-132` |
| `thumb_resolution_*` | 自动 = 0 (`zh:529`), 250x = 1, 300x = 2 | `arr:155-165` |
| `download_timeout_*` | 无上限 = 0 (`zh:973`), 10, 30, 50, 100, 200, 300 | `arr:134-152` |
| `multi_thread_download_*` | 1, 3, 5, 7 | `arr:174-186` |
| `preload_image_*` | 3, 5, 7, 11, 13, 17 | `arr:188-204` |
| `image_resolution_*` | 自动 = a (`zh:610`), 780x = 780, 1280x = 1280, 1600x = 1600, 2400x = 2400 (980x is commented out) | `arr:206-222` |
| `screen_rotation_*` | 系统默认 = 0 (`zh:558`), 竖屏 = 1 (`zh:559`), 横屏 = 2 (`zh:560`), 自动旋转 = 3 (`zh:561`) | `arr:224-236` |
| `reading_refresh_rate_*` | 系统默认 = 0 (`zh:563`), 60 Hz = 60, 90 Hz = 90, 120 Hz = 120, 屏幕最高 = -1 (`zh:567`) | `arr:238-252` |
| `reading_direction_*` | 从左至右 = 0 (`zh:569`), 从右至左 = 1 (`zh:570`), 从上至下 = 2 (`zh:571`) | `arr:264-274` |
| `page_scaling_*` | 原始尺寸 = 0 (`zh:573`), 匹配宽度 = 1 (`zh:574`), 匹配长度 = 2 (`zh:575`), 匹配屏幕 = 3 (`zh:576`), 固定缩放 = 4 (`zh:577`) | `arr:276-290` |
| `start_position_*` | 左上角 = 0 (`zh:579`), 右上角 = 1 (`zh:580`), 左下角 = 2 (`zh:581`), 右下角 = 3 (`zh:582`), 中心 = 4 (`zh:584`) | `arr:292-306` |
| `read_cache_size_*` | 40 MB = 40, 80 MB = 80, 160 MB = 160, 320 MB = 320, 640 MB = 640 | `arr:308-322` |
| `app_language_*` | 系统语言（默认） = system (`zh:767`), Deutsch = de, English = en, Español = es, Français = fr, 日本語 = ja, 한국어 = ko, ไทย = th, 中文（大陆） = zh-CN, 中文（香港） = zh-HK, 中文（臺灣） = zh-TW (`base:807-816`) | `arr:345-371` |
| `proxy_types` | 直接连接 (`zh:756`), 系统代理 (`zh:757`), HTTP, SOCKS | `arr:384-389` |

---

## 9. Default value mismatches (XML vs code)

XML `defaultValue` is what the preference framework uses when no value is stored. `Settings.java` reads use their own constants. They differ in these cases:

| Key | XML default | Code default | Cite |
|---|---|---|---|
| `gallery_site` | `1` (exhentai) | `0` (e-hentai) | `eh.xml:39`, `S.java:419` |
| `enable_analytics` | `true` | `false` | `priv.xml:19`, `S.java:1076` |
| `app_language` | `zh-CN` | `system` | `adv.xml:60`, `S.java:1245` |

All other keys checked match (theme, launch page, list mode, detail size, thumb size, history size 100, thumb resolution, screen rotation, refresh rate, transfer time 2, lightness 50, threads 3, preload 5, download order true, pagination true, read cache 160, hosts true, DoH false, fronting true, comment, rating, events, limits true) (`S.java:379-1561`).

Also: `ListPreference.onSetInitialValue` ignores the XML default and reads the stored value (`Pref/ListPreference.java:285-287`). So for list rows the XML `defaultValue` is not applied by the preference itself. What a fresh install shows before the first selection was not verified.

---

## 10. Not found / open items

- **Not found**: any Settings menu, search, or overflow menu in the action bar.
- **Not found**: a two-pane or tablet layout for Settings. Only `preference_widget_width` varies by size (section 1.5).
- **Not found**: category headers on any page. All six XML files contain no `PreferenceCategory`.
- **Not found**: a custom `preferenceTheme` or `alertDialogTheme`. Row and dialog look come from the default androidx and Material Components styles.
- **Not found**: the exact fragment transition animation between the headers list and a sub-page. Back-stack behavior is inferred from androidx defaults.
- **Not found**: the condition behind `EhTagDatabase.isPossible` (hides rows 20 and 21 on EH) and `ReadingRefreshRate.isSupported` (hides the refresh rate row). Not traced.
- **Not found**: contents of `FilterActivity`, `MyTagsActivity`, `UConfigActivity`, `BlackListActivity`, `HostsActivity`, `DirPickerActivity`, `LicenseActivity`, `WiFiServerActivity`, `WiFiClientActivity`.
- **Not found**: `dialog_donate` layout details and the update dialog opened by `AppUpdater.update`.
- **Not found**: a Privacy row for the lock pattern or screen-capture block. Strings exist (`zh:658-660, 844-845`) but no XML row uses them. `PrivacyFragment.onResume` dereferences the missing `pattern_protection` row (`PrivacyFragment.java:32-35`).
- **Not found**: rows for `export_download_items` and `import_download_items` in `dl.xml`, although the fragment has handlers (`DownloadFragment.java:66-67, 163-168`).
- **Open**: summaries for `download_thread`, `preload_image`, `image_size` and `download_timeout` are set once when the page is created (`DownloadFragment.java:91-106`). No refresh after a change was found. Behavior after selection was not verified.
- **Open**: Whether the title in the action bar stays in sync after a screen rotation (`configChanges` includes `screenSize`, `AndroidManifest.xml:184`). Not verified.
- **Open**: dialog button labels "确定" for OK are system strings (`android.R.string.ok`) and not in this repo's `strings.xml`.
- Only zh-CN was resolved. Other locales were not read.
