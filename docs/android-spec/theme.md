# Visual theme: Android UI spec (EhViewer 2.0.2.6 fork)

Scope: every colour, text size, elevation and chrome rule that makes up the Android look in light / dark / black, so iOS design tokens can be replaced by Android's. Read-only research; nothing was built or run.

Reference: `/Users/felix/Developer/ehviewer-android-reference-2.0.2.7`. All paths are relative to `app/src/main/`; `file:line`. Aliases: `T` = `res/values/themes.xml`, `C` = `res/values/colors.xml`, `S` = `res/values/styles.xml`, `D` = `res/values/dimens.xml`, `L` = `res/layout/`.

Colour notation: `#RRGGBB` opaque, `#AARRGGBB` when alpha is not FF. "lib default" = comes from a Material/AppCompat library that is not in this source tree (see Open questions).

## 0. What the app looks like

1. Light: white (#FFFFFF) window; solid teal (#009688) toolbar with white title/icons; status bar drawn teal-dark (#00796B); nav bar white with dark icons.
2. Light accent is purple (#E040FB): mini FABs, progress spinner, fast-scroller handle, detail group-name tag chips, "Read" button text, download-state text.
3. Light primary is teal (#009688): main FAB, tag chips, "Download" button text, detail header background, link-ish theme text.
4. Content cards (gallery rows, search bar, detail action card) are #F5F5F5 on white, 2dp corner, 2dp elevation, 2dp margin plus CardView compat padding; they read as light-grey tiles.
5. Dark: window/toolbar #323232 (grey_850), status bar #212121, nav bar #323232; cards #3A3A3A. The accent and primary collapse to grey (#616161 FABs/widgets) with white 70% secondary text; teal survives only in `colorPrimary`-driven bits (dialog buttons, ripples, button text on the theme switch).
6. Black: window/toolbar/status/nav all #000000; cards #191919; FABs #323232; text white 85% primary.
7. Detail header block: full-width coloured band (teal / #3A3A3A / black) behind cover + title; title, uploader are hard-coded white in every theme; category label is text-coloured with the category colour (not a chip).
8. Light list rows: title 16sp textColorPrimary (87% black), uploader/date/pages 14sp secondary (54% black), category chip = category colour with white uppercase 14sp text.
9. The reader (GalleryActivity) is always a dark theme: light and dark settings both load `AppTheme.Gallery` (parent `AppTheme.Dark`), black loads the black variant (`T:232-242`).
10. Navigation drawer: 160dp header image (`sadpanda_low_poly`) with 64dp circular avatar and white 14sp name, then Material NavigationView items on a window-background panel; a text-only "switch theme" strip is pinned at the bottom.

## 1. Custom theme attributes (resolved)

Declared in `res/values/attrs.xml:22-80`. Light = `BaseTheme` (`T:21-70`), Dark = `BaseTheme.Dark` (`T:89-141`), Black = `BaseTheme.Black` (`T:155-206`). "SecT" = `?android:textColorSecondary` (lib default, see section 2).

| Attribute | Light | Dark | Black |
|---|---|---|---|
| `colorPrimary` | #009688 (`T:22`, `C:129`->`C:78`) | #009688 (`T:90`) | #009688 (`T:156`) |
| `colorPrimaryDark` | #00796B (`T:31`, `C:130`->`C:79`) | #212121 grey_900 (`T:91`, `C:94`) | #000000 (`T:157`) |
| `colorAccent` | #E040FB (`T:32`, `C:131`->`C:81`) | #009688 (`T:92`) | #009688 (`T:158`) |
| `colorControlActivated` | not set (lib default) | #009688 (`T:93`) | #009688 (`T:159`) |
| `android:windowBackground` | #FFFFFF (`T:30`, `T:73`, `C:164`) | #323232 grey_850 (`T:102`, `C:96`) | #000000 (`T:168`) |
| `android:colorBackground` | not set (lib default, white) | #323232 (`T:103`) | #000000 (`T:169`) |
| `colorBackgroundFloating` | not set | #323232 (`T:104`) | #000000 (`T:170`) |
| `android:navigationBarColor` | #FFFFFF (`T:25`) | #323232 (`T:97`) | #000000 (`T:163`) |
| `android:windowLightNavigationBar` | true (`T:27`) | false (`T:99`) | false (`T:165`) |
| `popupWindowStyle` (assigned a colour, odd) | #F2F2F2 (`T:24`, `C:35`) | #2E2E2E (`T:96`, `C:36`) | #151515 (`T:162`, `C:37`) |
| `colorEdgeEffect` (overscroll glow) | #009688 (`T:34`) | #9E9E9E grey_500 (`T:106`) | #9E9E9E (`T:172`) |
| `dividerColor` | #20000000 (`T:35`, `C:172`) | #20FFFFFF (`T:107`, `C:173`) | #20FFFFFF (`T:173`) |
| `toolbarColor` | #009688 (`T:36`) | colorBackground = #323232 (`T:108`) | #000000 (`T:174`) |
| `textColorThemePrimary` | #009688 (`T:37`) | SecT (`T:109`) | SecT (`T:175`) |
| `textColorThemePrimary2` | #1D87E4 (`T:38`, `C:138`) | **not defined** | **not defined** |
| `textColorThemeAccent` | #E040FB (`T:39`) | SecT (`T:110`) | SecT (`T:176`) |
| `drawableColorPrimary` | #8A000000 54% black (`T:40`, `C:25`) | #FFFFFF (`T:111`, `C:27`) | #CCFFFFFF 80% white (`T:177`, `C:29`) |
| `drawableColorSecondary` | #42000000 26% black (`T:41`, `C:26`) | #4DFFFFFF 30% white (`T:112`, `C:28`) | #3DFFFFFF 24% white (`T:178`, `C:30`) |
| `drawableColorThemePrimary` | #009688 (`T:42`) | #FFFFFF (`T:113`) | #CCFFFFFF (`T:179`) |
| `contentColorPrimary` (card fill) | #F5F5F5 grey_100 (`T:43`, `C:45`) | #3A3A3A grey_825 (`T:114`, `C:46`) | #191919 grey_925 (`T:180`, `C:47`) |
| `contentColorThemePrimary` | #009688 (`T:44`) | = contentColorPrimary #3A3A3A (`T:115`) | #191919 (`T:181`) |
| `contentColorThemeAccent` | #E040FB (`T:45`) | #3A3A3A (`T:116`) | #191919 (`T:182`) |
| `contentColorReactive` (card fill, selector) | normal #F5F5F5 / activated #E0E0E0 grey_300 (`res/color/content_reactive_light.xml:20-21`, `C:49`) | normal #3A3A3A / activated #757575 grey_600 (`content_reactive_dark.xml:20-21`, `C:50`) | normal #191919 / activated #616161 grey_700 (`content_reactive_black.xml:20-21`, `C:51`) |
| `widgetColorThemePrimary` (main FAB, etc.) | #009688 (`T:47`) | #616161 grey_700 (`T:118`, `C:54`) | #323232 grey_850 (`T:184`, `C:55`) |
| `widgetColorThemeAccent` (mini FABs, scroller handle, slider) | #E040FB (`T:48`) | #616161 (`T:119`) | #323232 (`T:185`) |
| `progressColor` (ProgressView) | #E040FB (`T:49`, `C:57`) | #757575 grey_600 (`T:120`, `C:58`) | #616161 grey_700 (`T:186`, `C:59`) |
| `guideBackgroundColor` (tutorial overlay) | #E5009688 (`T:50`, `C:184`) | #E5303030 (`T:121`) | #E5000000 (`T:187`) |
| `guideTitleColor` / `guideTextColor` | textColorPrimaryInverse / SecondaryInverse (`T:51-52`) | textColorPrimary / Secondary (`T:122-123`) | same (`T:188-189`) |
| `tagGroupBackgroundColor` (namespace chip) | #E040FB (`T:53`, `C:61`) | #4A4A4A grey_775 (`T:124`, `C:62`) | #292929 grey_875 (`T:190`, `C:63`) |
| `tagBackgroundColor` (tag chip) | #009688 (`T:54`, `C:65`) | #4A4A4A (`T:125`, `C:66`) | #292929 (`T:191`, `C:67`) |
| `galleryDetailHeaderTitleColor` | textColorPrimaryInverse (`T:55`); **not referenced by any layout** | textColorPrimary (`T:126`) | textColorPrimary (`T:192`) |
| `galleryDetailHeaderBackgroundColor` | = contentColorThemePrimary #009688 (`T:56`) | = #3A3A3A (`T:127`) | #000000 (`T:193`) |
| `galleryDetailButtonBackgroundColor` | #F5F5F5 (`T:57-58`, `C:69`) | #424242 grey_800 (`T:128-129`, `C:70`) | #212121 grey_900 (`T:194-195`, `C:71`); **not referenced by any layout/Java** |
| `preferenceHeaderBackground` (activated row) | #EEEEEE grey_200 (`res/drawable/preference_header_background_light.xml:20`, `res/values/drawables.xml:19`) | #424242 (`..._dark.xml:20`) | #212121 grey_900 (`..._black.xml:20`) |
| `toolbarPopupTheme` | ThemeOverlay.AppCompat.Light (`T:62`) | ...Dark (`T:133`) | ...Dark (`T:198`) |
| `galleryDetailDivider` (1dp rule) | #20000000 (`res/drawable/divider_gallery_detail_light.xml`, `C:172`) | #20FFFFFF (`..._dark.xml`, `C:173`) | #20FFFFFF (`T:199`) |
| `limitCountBgColor` | #009688 (`T:65`, `C:216`) | #009688 (`T:136`, `C:217`) | #009688 (`T:201`, `C:218`) |
| `limits_shape_color` | #009688 (`T:66`, `C:219`) | #666666 grey_675 (`T:137`, `C:220`) | #666666 (`T:202`, `C:221`) |
| `home_shadow` | #CFCFCF grey_350 (`T:67`, `C:222`) | #3A3A3A (`T:138`, `C:223`) | #3A3A3A (`T:203`, `C:224`) |
| `iconColor` (icon fill in `v_*_dark_x24`, filter icons) | #F5F5F5 (`T:69`, `C:73`) | #F5F5F5 (`T:140`, `C:74`) | #F5F5F5 (`T:205`, `C:75`) |
| `gallerySliderBackgroundColor` (reader bottom bar) | not set (reader uses Gallery theme -> #424242 grey_800, `T:233`, `C:179`) | #424242 (`T:233`) | #212121 grey_900 (`T:241`, `C:180`) |
| `buttonStyle` | `ThemeChangeButtonStyleLight` (`T:28`; text #E040FB, bg #FFFFFF, `S:241-244`) | `...Dark` (`T:100`; text #009688, bg #323232, `S:246-249`) | `...Black` (`T:166`; text #009688, bg #000000, `S:251-255`) |

Notes:
- In dark/black, `textColorThemePrimary/Accent` resolve to the Material secondary text colour (white 70%), so the "Download"/"Read" button labels, tips and section links in the detail screen turn grey-white (`L:gallery_detail_header.xml:173,192`, `gallery_detail_info.xml`, `gallery_detail_tags.xml`).
- `colorAccent` is teal in dark/black but purple only in light. Anything reading `?attr/colorAccent` directly (`S:173` `ButtonInCard.Accent`, `S:229`) follows that.

## 2. Standard Material text colours

None of the three themes sets `textColorPrimary/Secondary/Tertiary/hint` except Black's primary override. Parents: Light = `Theme.MaterialComponents.Light` (`T:21`); Dark and Black = `Theme.MaterialComponents` (`T:89`, `T:155`). The values below for the unmodified attributes are the AppCompat/Material library defaults (the library source is not in this tree, so I could not read them; they are standard values, flagged in Open questions).

| Attribute | Light | Dark | Black |
|---|---|---|---|
| `android:textColorPrimary` | lib default: black 87% (#DE000000) | lib default: white #FFFFFF | **override** `@color/primary_text_material_black` (`T:171`): enabled #D9FFFFFF 85% white (`res/color/primary_text_material_black.xml:20`, `C:39`), disabled #4DFFFFFF 30% (`...:19`, `C:40`) |
| `android:textColorSecondary` | lib default: black 54% (#8A000000) | lib default: white 70% (#B3FFFFFF) | same as dark (not overridden) |
| `android:textColorTertiary` | lib default (not verified) | lib default (not verified) | lib default |
| hint | lib default: black 38% (#61000000) | lib default: white 50% (#80FFFFFF) | same as dark |
| `textColorPrimaryInverse` / `SecondaryInverse` | lib default (white-ish), only used by guide overlay (`T:51-52`) | n/a | n/a |

Hard-coded text colours that ignore the theme: item category text, tag text, detail header title/uploader, nav header display name, slider label are `@android:color/white` (`L:item_gallery_list.xml:68`, `item_gallery_tag.xml:28`, `gallery_detail_header.xml:74,88`, `nav_header_main.xml:54`, `S:180`).

## 3. How the theme is chosen

| Item | Value |
|---|---|
| Preference key | `Settings.KEY_THEME = "theme"` (`java/com/hippo/ehviewer/Settings.java:374`; stored as an int-in-string via `putIntToStr`, `Settings.java:388,396`) |
| Values | `THEME_LIGHT = 0`, `THEME_DARK = 1`, `THEME_BLACK = 2` (`Settings.java:376-378`); default 0 (`Settings.java:379`) |
| Settings UI | ListPreference key `theme`, entries 亮色 / 暗色 / 黑色 (`res/xml/eh_settings.xml:62-69`, `res/values/arrays.xml:48-58`, zh `strings.xml:509-511`); changing it calls `EhApplication.recreate()` (`java/com/hippo/ehviewer/ui/fragment/EhFragment.java:78-80`) |
| Drawer shortcut | A text button at the bottom of the nav drawer cycles light -> dark -> black -> light and recreates (`ui/MainActivity.java:432-435, 503-514`); label zh 亮色主题 / 暗色主题 / 黑色主题 (`strings.xml:22-24`); its text/background colours: light text #E040FB (`theme_change_light`, `C:32`) on #FFFFFF, dark/black text #009688 (`theme_change_other`, `C:33`) on #323232 / #000000 (`MainActivity.java:419-429`) |
| Auto switch | `KEY_THEME_AUTO_SWITCH = "theme_auto_switch"` default false (`Settings.java:405-409`, `eh_settings.xml:71-73`). If on: at startup system night mode forces `THEME_DARK` (`Settings.java:69-71`); on config change flips light<->dark only (never black) (`ui/EhActivity.java:100-110`); turning it on sets dark/light from system immediately (`EhFragment.java:115-121`) |
| Apply to every activity | `EhActivity.onCreate` calls `setTheme(getThemeResId(Settings.getTheme()))` before `super.onCreate` (`ui/EhActivity.java:46`). Each subclass maps the int to a style |
| `KEY_APPLY_NAV_BAR_THEME_COLOR` | exists (`Settings.java:411-416`) and triggers recreate (`EhFragment.java:81-83`) but `getApplyNavBarThemeColor()` is never read; no visual effect |

Activity -> style table (`getThemeResId`):

| Activity | Light | Dark | Black | Source |
|---|---|---|---|---|
| MainActivity (scenes, drawer) | `AppTheme.Main` -> `AppTheme.NoActionBar.Translucent` | `AppTheme.Main.Dark` | `AppTheme.Main.Black` | `ui/MainActivity.java:199-209`, `T:220-224` |
| ToolbarActivity subclasses (Filter, BlackList, Hosts, MyTags, DirPicker, License, UConfig, SetSecurity, ExcludedLanguages, WiFi server) | `AppTheme.Toolbar` -> `AppTheme.NoActionBar` | `AppTheme.Toolbar.Dark` | `AppTheme.Toolbar.Black` | `ui/ToolbarActivity.java:32-42`, `T:226-230` |
| SettingsActivity | `AppTheme.Settings` -> `AppTheme` | `.Dark` | `.Black` | `ui/SettingsActivity.java:42-52`, `T:244-248` |
| GalleryActivity (reader) | `AppTheme.Gallery` (parent `AppTheme.Dark`: dark even in light mode) | `AppTheme.Gallery.Dark` | `AppTheme.Gallery.Black` (parent `AppTheme.Black.NoActionBar`) | `ui/GalleryActivity.java:234-245`, `T:232-242` |
| TagSelectorActivity | `AppTheme.NoActionBar` | `AppTheme.Dark.NoActionBar` | `AppTheme.Black.NoActionBar` | `ui/TagSelectorActivity.java:55-65` |
| Splash | `SplashTheme` (BaseTheme, transparent window, fullscreen) | same | same | `T:250-257`, `AndroidManifest.xml:69` |
| Application default | `@style/AppTheme` | | | `AndroidManifest.xml:45` |

`AppTheme.Dark` / `.Black` have `AppTheme.Dark.NoActionBar` etc. children (`T:143-150,208-215`). All three bases inherit `windowDrawsSystemBarBackgrounds=true` (`T:26,98,164`).

## 4. Status bar and navigation bar

| Aspect | Light | Dark | Black | Source |
|---|---|---|---|---|
| Window status bar colour (MainActivity) | transparent | transparent | transparent | `res/values-v21/themes.xml:32-45` (`AppTheme*.NoActionBar.Translucent`: `statusBarColor=transparent`, `windowDrawsSystemBarBackgrounds=true`) |
| Colour actually seen under the status bar (MainActivity) | #00796B (colorPrimaryDark) | #212121 | #000000 | `ui/MainActivity.java:409` `mDrawerLayout.setStatusBarColor(getAttrColor(colorPrimaryDark))`; the root `EhDrawerLayout` has `fitsSystemWindows=true` (`L:activity_main.xml:26`) so the drawer layout paints that colour in the inset |
| Status bar icon appearance | not set in Java/themes (no `windowLightStatusBar`); library default | | | grep: no `windowLightStatusBar` anywhere |
| Navigation bar colour | #FFFFFF, light icons off (`windowLightNavigationBar=true`) | #323232 | #000000 | `T:25,27` / `T:97,99` / `T:163,165` |
| Toolbar activities / Settings / TagSelector status bar | not overridden: Material default `statusBarColor = ?colorPrimaryDark` (lib default) => #00796B / #212121 / #000000 | | | no `statusBarColor` item in `AppTheme.Toolbar*`/`Settings*` (`T:226-248`) |
| Drawer panel under nav bar | `?android:navigationBarColor` as NavigationView background | | | `L:activity_main.xml:55` |
| Reader (GalleryActivity) fullscreen | when `Settings.getReadingFullscreen()` is on: translucent status + nav flags and `SystemUiHelper` immersive sticky hide; the windowed state uses the dark Gallery theme | | | `ui/GalleryActivity.java:384-390`; show/hide at `:565-569, :889-891, :912-914`. `T:235` has `windowFullscreen` commented out |
| Reader backdrop | `android:colorBackground` of the Gallery theme (#323232 for Light/Dark settings, #000000 Black); detail screen sets window background black while transitioning | | | `GalleryActivity.java:376` (`setBackgroundColor(colorBackground)`), `GalleryDetailScene.java:1646` |
| Reader bottom seek panel | #424242 (Light/Dark) / #212121 (Black) | | | `L:activity_gallery.xml:91`, `T:233,241` |
| Reader page-number text | textColorSecondary; error text #F44336 red_500; progress ring colorPrimary #009688 | | | `GalleryActivity.java:376` |

Scene-level overrides: none found (`setStatusBarColor` appears only at `MainActivity.java:409`).

## 5. Toolbar

`ToolbarScene` inflates `res/layout/scene_toolbar.xml` (`java/com/hippo/ehviewer/ui/scene/ToolbarScene.java:51`). `ToolbarActivity` includes the same layout via `activity_toolbar.xml:19`.

| Property | Value | Source |
|---|---|---|
| Widget | `androidx.appcompat.widget.Toolbar` | `L:scene_toolbar.xml:24` |
| Height | `?attr/actionBarSize` (lib default 56dp portrait / 48dp landscape; not overridden anywhere in `res/values*`) | `scene_toolbar.xml:27` |
| Background | `?attr/toolbarColor` -> #009688 / #323232 / #000000 | `scene_toolbar.xml:29`, section 1 |
| Widget theme | `ThemeOverlay.AppCompat.Dark.ActionBar` (white title + icons in all three themes, since this overlay forces light-on-dark) | `scene_toolbar.xml:30` |
| Popup theme | `?attr/toolbarPopupTheme` -> Light overlay / Dark overlay / Dark overlay | `scene_toolbar.xml:31`, `T:62,133,198` |
| Title text | not styled in layout: AppCompat toolbar default (20sp medium, `textColorPrimary` of the Dark overlay = white) | lib default |
| Elevation | none on the Toolbar; a separate 8dp transparent->`#38000000` gradient strip `shadow_bottom` sits at the top of the content panel as a pseudo-shadow | `scene_toolbar.xml:39-42`, `res/drawable/shadow_bottom.xml:22-25`, `C:176` |
| Navigation icon | e.g. `v_arrow_left_dark_x24`, fill `@color/primary_drawable_dark` #FFFFFF | `ui/FilterActivity.java:61`, `res/drawable/v_arrow_left_dark_x24.xml:fillColor` |
| `ActionBarStyle` (for any real action bar) | background `?attr/toolbarColor` | `S:19-21` |
| Top list spinner bar | background `?attr/toolbarColor`, elevation 3dp, height 50dp | `L:scene_gallery_top_list.xml:27-28`, `D:156-157` |

Which scenes use what (checked by `extends`):

| Chrome | Scenes |
|---|---|
| `ToolbarScene` (solid toolbar) | `GalleryInfoScene`, `GalleryCommentsScene`, `GalleryPreviewsScene`, `SubscriptionsScene`, `QuickSearchScene`, `DownloadsScene` (also embeds a `SearchBar` helper, `DownloadsScene.java:88,118`), `DownloadLabelsScene`, `HistoryScene` |
| `BaseScene` with floating `SearchBar` card | `GalleryListScene` (`L:scene_gallery_list.xml:35-42`), `FavoritesScene` (`L:scene_favorites.xml:29`) |
| `BaseScene`, no bar | `GalleryDetailScene` (header band acts as the top), `EhTopListScene` (spinner bar above), `ProgressScene`, `SolidScene` |
| `ToolbarActivity` (separate activity with toolbar) | Filter, BlackList, Hosts, MyTags, DirPicker, License, UConfig, SetSecurity, ExcludedLanguages, WiFi server |
| Settings | `SettingsActivity` + `activity_settings.xml` (headers use `preferenceHeaderBackground`, `item_preference_header.xml`, title `TextAppearance.AppCompat.Medium` in textColorPrimary) |

## 6. FABs, SearchBar card, list cards, ripples

### 6.1 FloatingActionButton

| Item | Value | Source |
|---|---|---|
| Mini FABs (secondary actions) | `style Widget.Design.FloatingActionButton.Mini` (`fabSize=mini`, 40dp), `backgroundTint = ?attr/widgetColorThemeAccent` -> #E040FB / #616161 / #323232 | `L:scene_gallery_list.xml:52-80`, `S:194-196`, `D:115` (`fab_min_size 40dp`) |
| Main (expander) FAB | `Widget.Design.FloatingActionButton` (normal, 56dp), `backgroundTint = ?attr/widgetColorThemePrimary` -> #009688 / #616161 / #323232 | `scene_gallery_list.xml:83-87`, `scene_favorites.xml:114-118`, `scene_download.xml:153-157`, `D:114` |
| Search FAB (gallery list) | normal size, `widgetColorThemeAccent` | `scene_gallery_list.xml:98-107` |
| Icon tint | icons are `v_*_dark_x24` / `ic_baseline_filter_*_24` vector drawables filled `?attr/iconColor` = #F5F5F5 in all themes | `res/drawable/v_magnify_dark_x24.xml:26`, `ic_baseline_filter_none_24.xml:8`, `C:73-75` |
| Margins | `fab_layout_primary_margin 24dp`, `secondary 16dp`, container padding `corner_fab_margin 16dp` (downloads: right 3dp, bottom 70dp) | `D:112-123` |
| Elevation / ripple | Material defaults (not overridden) | lib default |

### 6.2 SearchBar (floating card)

| Item | Value | Source |
|---|---|---|
| Class | `SearchBar extends CardView` | `java/com/hippo/ehviewer/widget/SearchBar.java:61` |
| Style | `CardView.Normal`: radius 2dp, elevation 2dp (max 2dp), compat padding on, no content padding, background `?attr/contentColorPrimary` -> #F5F5F5 / #3A3A3A / #191919 | `S:212-220`, `L:scene_gallery_list.xml:42`, `scene_favorites.xml` |
| Margins | horizontal 6dp, top 8dp | `L:scene_gallery_list.xml:39-41`, `D:60,62` |
| Row height | 48dp, 48dp icon buttons with 12dp padding | `L:widget_search_bar.xml:27-34,48-53` |
| Title text (idle) | 20sp, `?android:textColorSecondary` | `widget_search_bar.xml:43-44` |
| Edit text | 16sp, background none, text/hint colours not set (lib default: textColorPrimary / hint 38%/50%) | `widget_search_bar.xml:62-63` |
| Suggestion list divider | 1dp `?attr/dividerColor` | `widget_search_bar.xml:83,89-90` |
| Icons | `v_magnify_x24` etc. fill `?attr/drawableColorPrimary` (#8A000000 / #FFFFFF / #CCFFFFFF) | `res/drawable/v_magnify_x24.xml:26` |

### 6.3 List item cards

| Item | Gallery list (`item_gallery_list.xml`, `item_gallery_list_new.xml`) | Download (`item_download.xml`) | History (`item_history.xml`) |
|---|---|---|---|
| Container | `CardView` style `CardView.Reactive` | same | includes `item_gallery_list` as `@+id/card` (`item_history.xml:23-25`) |
| Background | `?attr/contentColorReactive`: #F5F5F5 / #3A3A3A / #191919, activated (selected) #E0E0E0 / #757575 / #616161 | same | same |
| Corner / elevation | 2dp / 2dp (compat padding adds the shadow gutter, ~4dp each side) | same | same |
| Outer margin | 2dp (`layout_margin`) | 2dp | n/a |
| Thumb | 80dp x 120dp (`gallery_list_thumb_width/height`), aspect clamp 0.333..1.333 | same | same |
| Title | `CardTitle`: 16sp, `textColorPrimary`, max 2 lines, ellipsize end, margins L8 T4 R8 | same | same |
| Uploader / posted / pages / lang | `CardMessage`: 14sp, `textColorSecondary`, single line; uploader top margin 2dp | same | same |
| Category chip | `CardMessage` 14sp, white text, uppercase, padding 8/2/8/2dp, **background = category colour** via `setBackgroundColor`; grid variant uses a `TriangleDrawable` in category colour | same plus `read_progress` (`ReadProgress` 14sp `textColorPrimary`) | same |
| Rating | `SimpleRatingView`, 5 stars 16dp, filled star `#F9A825` (`yellow_800`), outline/half variants | same | same |
| Small icons | downloaded/favourited 16dp, fill `?android:textColorSecondary` | | |
| State text (download) | `?attr/textColorThemeAccent` (#E040FB light / SecT dark) | percent/speed 12sp | |
| Progress bar | `?android:attr/progressBarStyleHorizontal` (lib default tint = colorAccent) | | |
| Sources | `L:item_gallery_list.xml:18-68,70-76`, `S:45-55,98-108,117-127`, `res/drawable/v_star_x16.xml:26`, `res/drawable/v_heart_x16.xml:26`, `L:item_download.xml:18-165`, `GalleryAdapterNew.java:228-232,271-278` | | |

Selection highlight: card background switches via `state_activated` (`res/color/content_reactive_*.xml:20`). Grid tile selection overlay `tile_background_activated` = #7F9C27B0 (`res/values/drawables.xml:23`).

Ripple: lists use `Ripple.generateRippleDrawable(context, isDark, transparent)` (`ui/scene/download/DownloadsScene.java:507`, `HostsActivity.java:91`, `GalleryCommentsScene.java:245`); `Ripple` lives in a library not in this tree (Open questions). Detail header uses `?selectableItemBackgroundBorderless` (`L:gallery_detail_header.xml:85,114,170,188`) plus `Ripple.addRipple(view, isDarkTheme)` (`GalleryDetailScene.java:571-574`).

## 7. Navigation drawer

| Item | Value | Source |
|---|---|---|
| Container | `EhDrawerLayout` (`fitsSystemWindows=true`) holds stage layout, left `EhNavigationView`, right `EhDrawerView` | `L:activity_main.xml:22-104` |
| Left panel background | `?android:attr/windowBackground` (#FFFFFF / #323232 / #000000); inner `NavigationView` uses `?android:navigationBarColor` (same values) | `activity_main.xml:37,55` |
| Max width | 280dp (`drawer_max_width`) | `activity_main.xml:38`, `D:23` |
| Right drawer background | `?android:attr/windowBackground`, maxWidth 280dp | `activity_main.xml:100-102` |
| Header | height 160dp; background `ImageView` `sadpanda_low_poly` (user-replaceable), centerCrop; contents bottom-left, marginLeft 32dp, marginBottom 16dp | `L:nav_header_main.xml:20,23-30,32-38` |
| Avatar | 64dp circle (`image_circle`), bottom margin 16dp | `nav_header_main.xml:41-47` |
| Display name | white, 14sp (`text_small`) | `nav_header_main.xml:49-55` |
| Menu items | Homepage, Subscription, What's Hot, Top Lists, Favourite, History, Downloads, Settings (single-checkable group). Icons `v_*_black_x24` (black fill) tinted by NavigationView | `res/menu/nav_drawer_main.xml:20-65` |
| Item text/icon colours | not set anywhere: Material NavigationView defaults (unchecked on-surface, checked = `colorPrimary`; checked row gets a tinted pill) lib default | not in source |
| Bottom strip | `LimitsCountView` then "switch theme" `TextView` min 48dp tall, centred, colours as in section 3 | `activity_main.xml:68-90` |
| Divider | none defined | |
| Limits chip | background `limits_shape` solid `?attr/limits_shape_color`; reset button stroke 1dp `?attr/tagBackgroundColor` | `res/drawable/limits_shape.xml:6`, `reset_limits_shape.xml:6` |
| Scrim / insets | `insetForeground` transparent (`activity_main.xml:40,59`); scrim colour from library `DrawerLayout` (not in tree) | |

## 8. Gallery detail header block

Layout `res/layout/gallery_detail_header.xml` (inside `gallery_detail_content.xml`).

| Element | Spec | Source |
|---|---|---|
| Colour band | `View color_bg`, fills the top part, background `?attr/galleryDetailHeaderBackgroundColor` (#009688 / #3A3A3A / #000000), `elevation 4dp`; revealed with a 300 ms circular reveal only in light theme | `gallery_detail_header.xml:27-33`, `GalleryDetailScene.java:871-894,943` |
| Cover | `LoadImageView` 128dp x 192dp (`gallery_detail_thumb_*`), margin `keyline_margin` 16dp, fitCenter | `gallery_detail_header.xml:53-62`, `D:125-126,20` |
| Title | `@android:color/white`, 20sp (`text_little_large`), max 5 lines, ellipsize end, margins 16dp, top-aligned to cover | `gallery_detail_header.xml:64-75` |
| Uploader | white, 16sp (`text_little_small`), single line, top margin 8dp, borderless ripple | `gallery_detail_header.xml:77-89` |
| Category | **text colour = category colour** (`setTextColor(EhUtils.getCategoryColor)`), bold, uppercase, 8/2/8/2dp padding, top margin 12dp, no background | `gallery_detail_header.xml:91-106`, `GalleryDetailScene.java:964,1025` |
| More (dots) button | `v_dots_vertical_secondary_dark_x24`, fill `@color/secondary_drawable_dark` #4DFFFFFF, padding 12/16dp, borderless ripple | `gallery_detail_header.xml:108-121`, `res/drawable/v_dots_vertical_secondary_dark_x24.xml:27` |
| "New version" label | `ButtonNewVersion`, text `?attr/textColorThemePrimary2` (#1D87E4 light; undefined in dark/black), bg `new_version_style`: #E6FFEB3B, 9dp corners | `gallery_detail_header.xml:137-148`, `S:160-170`, `res/drawable/new_version_style.xml`, `C:152` |
| Action card | `MaterialCardView` with `CardView.Normal`: bg `contentColorPrimary` (#F5F5F5 / #3A3A3A / #191919), 2dp radius, 2dp elevation, side margin 16dp | `gallery_detail_header.xml:150-157`, `S:212-220` |
| 下载 (Download) button | `TextView` style `ButtonInCard` (AppCompat Button appearance = 14sp medium, bold, centred, min 48dp x 88dp, padding 8dp), text `?attr/textColorThemePrimary` -> #009688 light / SecT dark/black; borderless ripple, no fill | `gallery_detail_header.xml:164-173`, `S:150-158` |
| Vertical divider | 1dp `?attr/dividerColor`, 8dp top/bottom margin | `gallery_detail_header.xml:175-180` |
| 阅读 (Read) button | same style, text `?attr/textColorThemeAccent` -> #E040FB light / SecT dark/black | `gallery_detail_header.xml:182-192` |
| Dividers between sections | `?attr/galleryDetailDivider` 1dp, padding 16dp | `gallery_detail_content.xml:36-38` |
| Action icon row (heart, rate, share, torrent, archive, ...) | label `?android:textColorPrimary`, icons `v_*_primary_x48` filled `?attr/drawableColorThemePrimary` (#009688 / #FFFFFF / #CCFFFFFF), drawable padding 8dp | `gallery_detail_actions.xml:56,65,76,...`, `res/drawable/v_heart_primary_x48.xml:26`, `GalleryDetailScene.java:831-864` |
| Rating bar | `AppCompatRatingBar` with theme `RatingBarTheme`: control normal and activated both `#F9A825` yellow_800 | `gallery_detail_actions.xml:134-141`, `T:268-271` |
| Rating text / info table | `?android:textColorPrimary` | `gallery_detail_actions.xml:148`, `gallery_detail_info.xml:40-80` |
| Section links ("all comments", "all previews", "no tags") | `?attr/textColorThemeAccent` | `gallery_detail_info.xml:91`, `gallery_detail_tags.xml:31`, `gallery_detail_comments.xml:32`, `gallery_detail_previews.xml:42` |
| Tag chip | `item_gallery_tag` (`CardMessage` 14sp, white text) on `RoundSideRectDrawable(color)`: namespace chip = `tagGroupBackgroundColor`, tag chip = `tagBackgroundColor` | `item_gallery_tag.xml:20,28`, `GalleryDetailScene.java:1108-1143` |

## 9. Category colours

`EhUtils.getCategoryColor` (`java/com/hippo/ehviewer/client/EhUtils.kt:114-127`) returns the constants at `EhUtils.kt:35-45` (signed ints, decoded here); they equal the `colors.xml` entries. Same in all three themes.

| Category | Hex | `EhUtils.kt` | `colors.xml` |
|---|---|---|---|
| Doujinshi | #F44336 (red) | :35 | :147 |
| Manga | #FF9800 (orange) | :36 | :149 |
| Artist CG | #FBC02D (yellow 700) | :37 | :151 |
| Game CG | #4CAF50 (green) | :38 | :154 |
| Western | #8BC34A (light green) | :39 | :156 |
| Non-H | #2196F3 (blue) | :40 | :158 |
| Image Set | #3F51B5 (indigo) | :41 | :160 |
| Cosplay | #9C27B0 (purple) | :42 | :162 |
| Asian Porn | #9575CD (deep purple 300) | :43 | :166 |
| Misc | #F06292 (pink 300) | :44 | :168 |
| Unknown | #000000 | :45 | `unknown_bg` :169 |

Use: list chip background (white text), grid triangle, detail header text colour, category filter table (`CategoryText` bold subhead, mask `check_text_view_mask` #8A000000, `S:130-136`).

## 10. Typography

Dimens (`D:30-37`): `text_super_large` 24sp, `text_large` 22sp, `text_little_large` 20sp, `text_medium` 18sp, `text_little_small` 16sp, `text_small` 14sp, `text_super_small` 12sp, `text_more_super_small` 6sp. The app sets no custom font family (only `ClipTheme` sets `android:fontFamily` to a dimen, `S:233`, a bug, ignore).

| Use | Size / style | Colour | Source |
|---|---|---|---|
| Gallery row title (`CardTitle`) | 16sp, 2 lines, ellipsize | textColorPrimary | `S:45-55` |
| Row meta (`CardMessage`) | 14sp, 1 line | textColorSecondary | `S:98-108` |
| Multi-line message (`CardMessageMultipleLines`) | 14sp, 10 lines | textColorSecondary | `S:110-115` |
| Read progress | 14sp | textColorPrimary | `S:117-127` |
| Top list title | 20sp, 10 lines | textColorPrimary | `S:57-67` |
| Top list item | 18sp, padding 12/4dp | textColorSecondary | `S:81-96` |
| "Goto" message | 14sp | textColorTertiary | `S:69-79` |
| Detail title | 20sp white | | `gallery_detail_header.xml:75` |
| Detail uploader | 16sp white | | `gallery_detail_header.xml:89` |
| Detail category | AppCompat default size (14sp from TextView default), bold uppercase | category colour | `gallery_detail_header.xml:91-106` |
| Detail buttons | `TextAppearance.AppCompat.Button` (14sp medium) + bold | see section 8 | `S:150-158` |
| Category filter chip text | `TextAppearance.AppCompat.Subhead` (16sp) bold | | `S:130-136` |
| Category section title | `TextAppearance.AppCompat.Small` (12sp) bold | `textColorThemeAccent` | `S:138-148` |
| Search bar idle title | 20sp | textColorSecondary | `widget_search_bar.xml:43` |
| Search bar input | 16sp | lib default | `widget_search_bar.xml:62` |
| Drawer name | 14sp white | | `nav_header_main.xml:54-55` |
| Toolbar title | AppCompat default (20sp) white | | lib default |
| Preference header title | `TextAppearance.AppCompat.Medium` (18sp) | textColorPrimary | `item_preference_header.xml:52-55` |
| Empty-state tips | `TextAppearance.AppCompat.Medium` (18sp), centred, width 228dp, 16dp drawable padding | lib default text colour | `L:scene_history.xml:tip`, `scene_download.xml:tip` |
| Download %/speed | 12sp | | `item_download.xml:151,160` |
| Reader page number / error | 56sp / 24sp | | `D:150-151` |
| Slider label | 12sp white; thickness 2dp, radius 6dp, colour `widgetColorThemeAccent` | | `S:176-183` |
| Guide overlay | title `TextAppearance.AppCompat.Title` (20sp), text `Subhead` (16sp) | guide colours | `S:198-210` |
| Dialog text | AlertDialog defaults (title 20sp, body 16sp, lib default) | | |

## 11. Dialogs, snackbar, progress, refresh, scrollers, controls

| Component | Spec | Source |
|---|---|---|
| Dialogs | built with `androidx.appcompat.app.AlertDialog.Builder` (56 files; zero `MaterialAlertDialogBuilder`); no `alertDialogTheme`/`dialogTheme` override in any theme, so they take the Material Components Alert theme of the parent (surface background, button text = colorPrimary #009688 in all three themes) lib default | grep over `java/`, `T` |
| Dialog surface | light white; dark/black from `colorBackgroundFloating` (#323232 / #000000) | `T:104,170` |
| Toast / Snackbar | default Material Snackbar (dark inverse surface); `EhDrawerLayout` shifts "above-snack" views (FABs) when a Snackbar appears; no custom colours | `ehviewer/widget/EhDrawerLayout.java:74-100` |
| `ProgressView` (spinner) | colour `?attr/progressColor` (#E040FB / #757575 / #616161), indeterminate, min 48dp (Small 16dp, Large 76dp) | `S:27-43`, `java/com/hippo/widget/ProgressView.java:87-88` |
| Pull-to-refresh | header colour scheme cycles `loading_indicator_*`: red #E53935, purple #AA00FF, blue #1D87E4, cyan #00ACC1, green #7CB342, yellow #F9A825 (same in all themes) | `java/com/hippo/widget/ContentLayout.java:102-108`, `C:136-141` |
| Fast scroller handle | `HandlerDrawable` coloured `?attr/widgetColorThemeAccent` (#E040FB / #616161 / #323232); scroller strip 30dp wide, padding 20/8/4/8dp | `ContentLayout.java:98-101`, `DownloadsScene.java:546-548`, `HistoryScene.java:151-153`, `L:scene_history.xml` |
| Slider | colour `?attr/widgetColorThemeAccent`, 2dp track, 6dp thumb radius | `S:176-183` |
| Go-to page pagination | selected `?attr/drawableColorThemePrimary`, unselected `?attr/drawableColorSecondary`, 14sp | `L:scene_download.xml:~80-90` |
| Checkbox/switch/radio | no tint overrides; use `colorControlActivated`: dark/black #009688, light lib default | `T:93,159` |
| Edge effect (overscroll glow) | `?attr/colorEdgeEffect` (teal / #9E9E9E / #9E9E9E) | `res/values-v21/themes.xml:21,25,29` |
| Comment edit text | overlay colorPrimary #009688, colorAccent white | `T:262-266` |
| Selected list item | card fill `contentColorReactive` activated colour; list selector via ripple | section 6.3 |

## 12. Drawables/shapes that define chrome

| Drawable | Colour | Source |
|---|---|---|
| `shadow_bottom` (below toolbar) | gradient transparent -> #38000000, 8dp tall, angle 90 | `res/drawable/shadow_bottom.xml:22-25`, `C:176` |
| `divider_gallery_detail_light/dark` | 1dp solid #20000000 / #20FFFFFF | `res/drawable/divider_gallery_detail_*.xml`, `C:172-173` |
| `preference_header_background_*` | activated: #EEEEEE / #424242 / #212121; else transparent | `res/drawable/preference_header_background_*.xml:20-21` |
| `home_item_shape` | solid `?attr/tagBackgroundColor` | `res/drawable/home_item_shape.xml:4` |
| `limits_shape` / `reset_limits_shape` | solid `?attr/limits_shape_color` / 1dp stroke `?attr/tagBackgroundColor` | `res/drawable/limits_shape.xml:6`, `reset_limits_shape.xml:6` |
| `new_version_style` | #E6FFEB3B, radius 9dp | `res/drawable/new_version_style.xml` |
| `tile_background` | activated -> #7F9C27B0 (`tile_background_activated`), else transparent | `res/drawable/tile_background.xml:21-22`, `res/values/drawables.xml:23` |
| Tag chips | `RoundSideRectDrawable(colour)` created in code (full-height pill) | `GalleryDetailScene.java:1123,1143` |
| Vector icon fills | `*_dark_x24`: `?attr/iconColor` #F5F5F5 or `@color/primary_drawable_dark`; `*_x24`: `?attr/drawableColorPrimary`; `*_primary_x48`: `?attr/drawableColorThemePrimary`; `*_black_x24`: #000000 (nav menu icons, tinted by NavigationView) | e.g. `res/drawable/v_magnify_dark_x24.xml:26`, `v_heart_x24.xml:26`, `v_heart_primary_x48.xml:26`, `v_download_black_x24.xml:26` |
| Other palette consts | lock pattern regular #8A000000 / #8AFFFFFF, success teal, error #F44336 (`C:187-190`); black overlay #66000000 (`C:198`); `translucent_bg` #80FFFFFF (`C:133`); unused `socket*` (`C:202-213`) | |

Grey ladder used by the dark/black themes (`C:91-126`): 975 #080808, 950 #111111, 925 #191919, 900 #212121, 875 #292929, 850 #323232, 825 #3A3A3A, 800 #424242, 775 #4A4A4A, 750 #525252, 700 #616161, 675 #666666, 600 #757575, 500 #9E9E9E, 350 #CFCFCF, 300 #E0E0E0, 200 #EEEEEE, 100 #F5F5F5.

## Open questions

1. Library defaults not verifiable from this tree (no AppCompat/Material resources on disk; a gradle-cache search timed out): exact `textColorPrimary/Secondary/Tertiary/hint` values for Light, Dark and the dark `textColorSecondary` (assumed 87%/54% black and white / 70% white, section 2); `textColorTertiary` in all themes; `colorControlActivated` in light; Toolbar title size; `actionBarSize` (assumed 56dp/48dp); default dialog button colour and surface; Material NavigationView checked/unchecked item icon, text colour and pill background; default Material Snackbar colours; Material FAB elevation and ripple.
2. `?attr/textColorThemePrimary2` is defined only in the light theme (`T:38`) yet is referenced by `L:gallery_detail_header.xml:147` and `dialog_donate.xml:131`. In dark/black it is unresolved: Android may fall back or throw. Behaviour on dark themes (label visible? crash?) is unknown.
3. `popupWindowStyle` is assigned a `@color` (`T:24,96,162`), which is a type misuse; whether any popup actually uses these colours is unconfirmed.
4. `Ripple.generateRippleDrawable` and `Ripple.addRipple` (`com.hippo.ripple`) are not in this source tree; ripple colours/alpha for light vs dark are unknown. The `HandlerDrawable` shape/size and the hippo `DrawerLayout` scrim colour and status-bar painting (`setStatusBarColor` implementation) are also in missing library code.
5. Status-bar icon contrast (light/dark icons) is never set in code or themes, so it follows the library default for `Theme.MaterialComponents`; not verified.
6. The grid item tile (`item_gallery_grid_new.xml`) and `TriangleDrawable` geometry were only skimmed; thumb overlay colours for grid mode may need a separate pass.
7. `galleryDetailHeaderTitleColor` and `galleryDetailButtonBackgroundColor` are declared per theme but no layout or Java reads them (grep); the real header uses hard-coded white and the card colour.
8. Settings screens (preference rows, switch, list dialogs) were not traced beyond headers; their colours come from the custom `com.hippo.preference.*` classes and library defaults.
