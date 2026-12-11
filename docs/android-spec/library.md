# 收藏 / 下载 / 历史 屏幕规格（Android 参考实现）

来源：EhViewer 2.0.2.6（SXJ fork），`/Users/felix/Developer/ehviewer-android-reference-2.0.2.7`。
只描述 Android 现有行为，不含 iOS 实现建议。

## 0. 约定

- 引用格式 `(路径:行号)`。路径默认相对于 `app/src/main/`；`res/` 下为资源，`java/` 下为代码。
- 数值：dp/sp 已解析为数字。`@dimen` 按限定符解析（见 D、E 节）。
- 字符串：中文取 `res/values-zh-rCN/strings.xml`，无则回退 `res/values/strings.xml`（标注 "base"）。
- 抽屉、SearchBar 内部、FabLayout 内部、Toolbar 基类见 shell.md，这里只写三个屏幕如何使用它们。
- "未找到" 表示在本次范围内没有定位到实现。

### 0.1 三个屏幕的共同结构

| 屏幕 | 基类 | 顶部 | 列表容器 | 右侧抽屉 |
|---|---|---|---|---|
| 收藏 FavoritesScene | `BaseScene` (`java/com/hippo/ehviewer/ui/scene/gallery/list/FavoritesScene.kt:103`) | `SearchBar`（`res/layout/scene_favorites.xml:29-36`） | `ContentLayout`（`scene_favorites.xml:24-27`） | 收藏夹列表（`FavoritesScene.kt:454-503`） |
| 下载 DownloadsScene | `ToolbarScene`（`java/com/hippo/ehviewer/ui/scene/download/DownloadsScene.java:113`） | 标准 Toolbar | 自有 `MyEasyRecyclerView`（`res/layout/scene_download.xml:53-57`） | 标签列表（`DownloadsScene.java:730-736`） |
| 历史 HistoryScene | `ToolbarScene`（`java/com/hippo/ehviewer/ui/scene/history/HistoryScene.java:80`） | 标准 Toolbar | `EasyRecyclerView`（`res/layout/scene_history.xml:28-31`） | 无 |

## A. 收藏 FavoritesScene

布局：`res/layout/scene_favorites.xml`。代码：`java/com/hippo/ehviewer/ui/scene/gallery/list/FavoritesScene.kt`。

### A1 顶部 SearchBar

- SearchBar 样式 `CardView.Normal`，宽 match_parent，高 wrap_content（`scene_favorites.xml:29-33`）。
- 边距：左右 `@dimen/gallery_search_bar_margin_h`，上 `@dimen/gallery_search_bar_margin_v`（`scene_favorites.xml:34-36`）。
  - 数值：`gallery_search_bar_margin_h` = 6dp（`res/values/dimens.xml:60`）；`gallery_search_bar_margin_v` = 8dp（`res/values/dimens.xml:62`）。
- 左侧图标：`DrawerArrowDrawable`（菜单 ↔ 返回箭头）（`FavoritesScene.kt:296-300`）。
  - 点击：搜索模式下退出搜索；否则切换左侧（导航）抽屉（`FavoritesScene.kt:654-665`）。
- 右侧图标：`v_magnify_x24`（`FavoritesScene.kt:301-306`）。
  - 点击：未搜索时进入搜索模式；搜索模式下提交搜索（`FavoritesScene.kt:668-681`）。
- 标题文字（`FavoritesScene.kt:369-398`）：
  - 当前收藏夹名 `favCatName`：`favCat` 为 0-9 时取云端收藏夹名（`Settings.getFavCat()`，即服务器返回的 `catArray`）；`FAV_CAT_LOCAL` 时为 "本地收藏"；其它为 "云端收藏"（`FavoritesScene.kt:376-384`）。
  - 无关键字：`favorites_title` = `%s`，即只显示收藏夹名（`values-zh-rCN/strings.xml:780`）。
  - 有关键字：`favorites_title_2` = `%1$s - %2$s`，即 "收藏夹名 - 关键字"（`values-zh-rCN/strings.xml:781`）。
- 搜索框提示文字（hint）：`favorites_search_bar_hint` = "搜索 %s"（`values-zh-rCN/strings.xml:779`）。提示前置一个放大镜图标，尺寸为编辑框字号 × 1.25（`FavoritesScene.kt:400-411`）。
- 标题点击进入搜索模式（`FavoritesScene.kt:642-651`）。
- 搜索模式进入/退出（`FavoritesScene.kt:1048-1066`）。左侧图标在搜索模式下变为返回箭头。
- 有收藏夹切换时，`mHelper.refresh()` 之前会清空关键字（`FavoritesScene.kt:576-581`）。

### A2 FAB 集群

`scene_favorites.xml:38-120` 中 `FabLayout`，内边距右 `corner_fab_margin`（16dp，`res/values/dimens.xml:121`）、下 `corner_fab_margin`（`scene_favorites.xml:42-43`）。

XML 子项顺序即 secondary 索引。mini 样式为 `Widget.Design.FloatingActionButton.Mini`（`res/values/styles.xml:194-196`，`fabSize=mini`，像素尺寸由 Material 库决定，本次未核实）。

| 索引 | 图标 (drawable) | XML 初始可见性 | 普通模式 | 选择模式 | 行为 |
|---|---|---|---|---|---|
| 0 | `v_go_to_dark_x24` | 可见 (`scene_favorites.xml:45-50`) | 显示 | 隐藏 | 跳页/跳日期（`FavoritesScene.kt:835-837, 734-814`） |
| 1 | `v_refresh_dark_x24` | 可见 (`:52-57`) | 显示 | 隐藏 | `mHelper.refresh()`（`FavoritesScene.kt:839`） |
| 2 | `v_download_dark_x24` | gone (`:59-65`, 隐藏于 :63) | 隐藏 | 显示 | 批量下载（`FavoritesScene.kt:886-896`） |
| 3 | `v_delete_dark_x24` | gone (`:67-73`) | 隐藏 | 显示 | 删除收藏（确认框，`FavoritesScene.kt:898-912`） |
| 4 | `v_folder_move_dark_x24` | gone (`:75-81`) | 隐藏 | 显示 | 移动到收藏夹（`FavoritesScene.kt:914-926`） |
| 5 | `v_random_dark_x24` | 可见 (`:83-88`) | 显示 | 隐藏 | 异步随机收藏（仅 `mHelper.canGoTo()` 时，`FavoritesScene.kt:841-846`） |
| 6 | `v_random_dark_x24`，`scaleX=-1` | 可见 (`:90-96`, 镜像于 :94) | 显示 | 隐藏 | 从当前已加载页随机打开（`FavoritesScene.kt:849-852, 1671-1681`） |
| 7 | `ic_twotone_sort_24` | 可见 (`:98-103`) | 显示 | 隐藏 | 打开排序对话框：本地/云端各自的排序（`FavoritesScene.kt:854-865`） |
| 8 | `v_check_dark_x24` | gone (`:105-111`) | 隐藏 | 显示 | 全选/取消全选（`FavoritesScene.kt:928-930, 972-985`）；图标在 `check` / `check_all` 间切换（`:1039-1043`） |
| 主 | `AddDeleteDrawable`（+ ↔ ×） | `FabLayout` 主按钮 (`:114-118`) | 展开切换 | 退出选择模式 | 展开时图标变为删除态（`FavoritesScene.kt:715-721`）；点击：选择模式退出，否则切换展开（`:723-732`） |

- 显示切换：`showNormalFabs` 延迟 300ms 执行（`FavoritesScene.kt:934-953`）；`showSelectionFabs` 立即执行（`:956-970`）。
- 进入选择模式时自动展开、取消 autoCancel（`FavoritesScene.kt:995-1000`）。
- 普通模式的 secondary 在 `FabLayout` 中按 `setSecondaryFabVisibilityAt` 控制（`FavoritesScene.kt:937-945`）。

### A3 右侧抽屉（收藏夹列表）

- 抽屉内容：`res/layout/drawer_list_rv.xml`。顶部 Toolbar（`:24-32`）、标题 `collections` = "收藏夹"（`FavoritesScene.kt:464`，`values-zh-rCN/strings.xml:788`）、菜单 `drawer_favorites`（`FavoritesScene.kt:465`）。
- 抽屉菜单 `res/menu/drawer_favorites.xml:22-26`：`action_default_favorites_slot`，图标 `v_heart_box_dark_x24`，`showAsAction=always`，标题 "默认收藏夹"（`values-zh-rCN/strings.xml:785`）。
  - 点击弹窗项：让我选择（`values-zh-rCN/strings.xml:786`）、本地收藏（`:778`）、以及 10 个云端收藏夹名。写入 `Settings.putDefaultFavSlot(which - 2)`（`FavoritesScene.kt:470-482`）。
- 列表：`LinearLayoutManager` + `DividerItemDecoration(VERTICAL)`（`FavoritesScene.kt:490-497`）。
- 列表行布局：`res/layout/item_drawer_favorites.xml`，横向 LinearLayout，`minHeight=?attr/listPreferredItemHeightSmall`（`:18-24`）。左 `key`（文字，权重 1，左内边距 `listPreferredItemPaddingLeft`，`:26-34`）；右 `value`（计数，右内边距 `listPreferredItemPaddingRight`，`:36-43`）。字体 `textAppearanceListItemSmall`。
- 行内容（`FavoritesScene.kt:1694-1730`）：
  - 第 0 行：本地收藏 `local_favorites` = "本地收藏"，计数 = 本地收藏数（`:1706-1708`）。
  - 第 1 行：云端收藏 `cloud_favorites` = "云端收藏"，计数 = 云端 10 个收藏夹计数之和（`:1710-1712`）。
  - 第 2-11 行：10 个云端收藏夹，名称 = 服务器返回的 catArray（默认名 "Favorites 0"…"Favorites 9"，`java/com/hippo/ehviewer/Settings.java:932-935`），计数 = countArray（`:1714-1719`）。
  - 行数：catArray 未加载时为 2，加载后为 12（`:1724-1729`）。
- 点击行（`FavoritesScene.kt:547-583`）：`newFavCat = position - 2`；与当前相同则忽略；否则清空关键字、设置收藏夹、刷新列表并关闭抽屉。
- "全部" 行：未找到。第 1 行标题是 "云端收藏"，不是 "全部"（`values-zh-rCN/strings.xml:777`）。`category_all` 在收藏页未引用。
- 新手引导：首次进入显示 "从右侧滑动来选择收藏夹"（`values-zh-rCN/strings.xml:799`，`FavoritesScene.kt:339-363`）。

### A4 选择（多选）模式

- 进入：长按行（`FavoritesScene.kt:609-624`）。已在选择模式时点击行切换选中（`:585-586`）。
- 选择模式下左右抽屉锁定（`FavoritesScene.kt:1005-1007`），退出后解锁（`:1023-1025`）。
- 选中计数为 0 时自动退出选择模式（`FavoritesScene.kt:1035-1037`）。
- 选择模式下 SearchBar 标题/图标点击被忽略（`FavoritesScene.kt:644-646, 656-658, 670-672`）。
- 动作条：没有 ActionBar。动作全部在 FAB 集群（A2 中 2、3、4、8 项）。
- 删除确认框：标题 `delete_favorites_dialog_title` = "删除收藏"（`values-zh-rCN/strings.xml:782`），正文 `delete_favorites_dialog_message` = "删除 %d 项收藏？"（`:783`），`FavoritesScene.kt:898-911`。
- 移动对话框：标题 `move_favorites_dialog_title` = "移动收藏"（`:784`），列表为本地收藏 + 10 个云端收藏夹名（`FavoritesScene.kt:914-926`）。

### A5 列表项

- 列表项布局：`FavoritesAdapter` 继承 `GalleryAdapter`（`FavoritesScene.kt:1223-1226`），列表模式取 `Settings.getListMode()`（`:274`）。
- `GalleryAdapter.onCreateViewHolder` 的 TYPE_LIST 与 default 使用 `res/layout/item_gallery_list.xml`（`java/com/hippo/ehviewer/ui/scene/gallery/list/GalleryAdapter.java:172-173`）；TYPE_GRID 使用 `item_gallery_grid`（`:175-176`）。
- 即：收藏列表与画廊列表共用 `item_gallery_list.xml`。
- `item_gallery_list.xml` 结构（`res/layout/item_gallery_list.xml`）：
  - 根卡片：样式 `CardView.Reactive`（`:18`），外边距 2dp（`:21`）。
  - 缩略图 `FixedThumb`：XML 宽 80dp、高 120dp（`:29-30`，值见 `res/values/dimens.xml:43-44`），宽高比 0.333-1.333（`:31-32`），重试 `click`（`:33`）。
  - 标题 `title`：样式 `CardTitle`（`:37`），左右边距 8dp，上边距 4dp（`:41-43`）。
  - 上传者 `uploader`：样式 `CardMessage`，上边距 2dp（`:47-53`）。
  - 分类 `category`：白字、全大写，内边距左右 8dp、上下 2dp，下边距 8dp（`:55-68`）。
  - 评分 `rating`：`SimpleRatingView`，底边距 4dp（`:70-76`）。
  - 发布时间 `posted`：右边距 6dp，底边距 4dp（`:78-86`）。
  - 右下 LinearLayout：下载图标 `downloaded` 16×16dp、收藏图标 `favourited` 16×16dp（默认 gone）、`simple_language`、`pages`（`:88-125`）。
- 运行时覆盖：`GalleryAdapter` 在构造时测量 `item_gallery_list_thumb_height.xml`（宽 1024px，高 wrap），缩略图高 = 测量高，宽 = 高 × 2 / 3（`GalleryAdapter.java:95-98`），创建 ViewHolder 时写入 LayoutParams（`:184-186`）。因此 XML 的 80×120dp 实际不生效。
- 绑定字段：标题、上传者、分类、发布时间、页数、语言（`GalleryAdapter.java:211-243`）。`downloaded`/`favourited` 图标的显隐未追踪。
- 列表间距：收藏页不添加 `MarginItemDecoration`，只添加 `DividerItemDecoration`（仅右侧抽屉，`FavoritesScene.kt:492-497`）。列表行间距只来自卡片的 2dp 外边距。
- 点击行：普通模式打开 `GalleryDetailScene`，并带缩略图过渡（`FavoritesScene.kt:588-603`）。
- 选择模式下选中态样式：`GalleryAdapter` 与 `FavoritesScene` 中未找到，由 `EasyRecyclerView` 的 choice 模式处理。

### A6 分页、加载、空、错误状态

- 列表由 `GalleryInfoContentHelper` 驱动（`FavoritesScene.kt:1236-1262`，基类 `java/com/hippo/ehviewer/widget/GalleryInfoContentHelper.java:31`）。
- 没有 PaginationIndicator。翻页通过 "跳页" 对话框（A2 的 0 号）或 "跳日期" 对话框实现（`FavoritesScene.kt:734-814`）。
  - 对话框标题 "跳页"（`values-zh-rCN/strings.xml:344`），提示 "第 %1$d 页，共 %2$d 页"（`values-zh-rCN/strings.xml:231`）。
  - 错误：非法数字 "非法数字"（`values-zh-rCN/strings.xml:99`）；越界 "越界"（`:90`）。
  - 日期跳转无数据时 Toast "当前列表没有更多数据"（`values-zh-rCN/strings.xml:156`，`FavoritesScene.kt:760`）。
- 下一页 URL 缺失时 Toast "没找到下一页"（`values-zh-rCN/strings.xml:155`，`FavoritesScene.kt:1429-1434`）。
- 首次加载：`mHelper.firstRefresh()`，只执行一次（`FavoritesScene.kt:329-332`）。
- 加载中：`ContentLayout` 的 ProgressView（`java/com/hippo/widget/ContentLayout.java:60, 849-851`）。
- 空状态：`mHelper.setEmptyString("什么都没有找到")`（`FavoritesScene.kt:270`，`values-zh-rCN/strings.xml:150`）。ContentLayout 的 `showEmptyString` 显示该文字（`ContentLayout.java:858-860`），文字在 tip 视图（`:853-856`），图标 `big_sad_pandroid`（`:353-355`）。
- 错误：`onGetException` 中，若已有内容则 Toast，若在 tip 视图则在 tip 中显示；文字为 `ExceptionUtils.getReadableString(e)`，无异常时为 "奇怪的错误"（`values-zh-rCN/strings.xml:80`，`ContentLayout.java:816-835`）。
- 收藏页的本地收藏空列表：`onGetFavoritesLocal` 返回 0 条（`FavoritesScene.kt:1113-1114`），进入空状态。

## B. 下载 DownloadsScene

布局：`res/layout/scene_download.xml`。菜单：`res/menu/scene_download.xml`。代码：`java/com/hippo/ehviewer/ui/scene/download/DownloadsScene.java`，子模块在 `part/`。

### B1 Toolbar 与标题

- 标题（`DownloadsScene.java:320-330`）：`scene_download_title_new` = "%s(%s)"（`values/strings.xml:443`，base）。中文无覆盖，因此显示为 "<标签名>(<数量>)"。
  - 第一参数：当前标签，若为空则用 "默认"（`values-zh-rCN/strings.xml:376`，`DownloadsScene.java:323`）。
  - 第二参数：当前列表条数（`:324`）。
- 导航图标：`v_arrow_left_dark_x24`（`DownloadsScene.java:573`）。
- 菜单：`R.menu.scene_download`（`DownloadsScene.java:606`）。

### B2 菜单（图标 vs 溢出）

来源 `res/menu/scene_download.xml`。

| 菜单项 | 图标 | showAsAction | 标题 | 位置 |
|---|---|---|---|---|
| `action_start_all` | `v_play_dark_x24`（`:173`） | always（`:175`） | "全部开始"（`values-zh-rCN/strings.xml:395`） | 工具栏图标 |
| `action_stop_all` | `v_pause_dark_x24`（`:179`） | ifRoom（`:181`） | "全部停止"（`:396`） | 空间够则图标 |
| `sort_download_list` | `ic_sort_filter`（`:24`） | ifRoom（`:26`） | "排序"（`:379`） | 空间够则图标，内含子菜单 |
| `action_reset_reading_progress` | 无 | never（`:186`） | "重置阅读进度"（`:397`） | 溢出 |
| `search_download_gallery` | 无 | never（`:191`） | "搜索画廊"（`:398`） | 溢出 |
| `import_local_archive` | 无 | never（`:196`） | "导入本地压缩包"（`:989`） | 溢出 |
| `import_local_album` | 无 | never（`:201`） | "导入本地相册"（`:1001`） | 溢出 |

- `sort_download_list` 子菜单（`:27-168`）三组：
  - 按状态过滤（`filter_by_status`，`:28-57`）：全部、已下载、未启动、等待中、下载中、失败。
  - 按类型过滤（`filter_by_kind`，`:58-115`）：全部、MISC、DOUJINSHI、MANGA、ARTIST CG、GAME CG、IMAGE SET、COSPLAY、ASIAN PORN、NON-H、WESTERN、UNKNOWN、本地导入。这些类型名在 `values/strings.xml:72-82`（`translatable=false`），"本地导入" 为 `values-zh-rCN/strings.xml:1000`。
  - 排序（`sort`，`:117-166`，showAsAction=always 但位于子菜单）：默认、按 ID 升/降、按创建时间升/降、按评分升/降、按名称升/降、按文件大小升/降。
- 上述子菜单项统一由 `mSearchController.gotoFilterAndSort(id)` 处理（`DownloadsScene.java:664-694`）。
- 菜单项点击在选择模式下被忽略（`DownloadsScene.java:614`）。

### B3 分类 Spinner

- `category_spinner`：`Spinner`，`visibility="gone"`（`res/layout/scene_download.xml:22-29`，gone 于 :28）。
- 代码会初始化（`DownloadsScene.java:395-467`），项为 "全部"（`category_all`，`values-zh-rCN/strings.xml:987`）及各分类。
- 代码中没有任何地方把它设为 `VISIBLE`（`DownloadsScene.java` 中仅 189、396、412、413、467 引用它）。因此在 Android 上不可见。分类过滤的实际入口只有菜单中的 "根据类型过滤"。
- 注意：布局中 `layout_marginVertical="3.dp"`（`scene_download.xml:26`）使用非标准单位字面量，本次未验证 aapt 对它的处理。

### B4 PaginationIndicator 与 FastScroller

- 列表容器：`RecyclerView` 占 `layout_weight=5`（`scene_download.xml:53-57`），底部为 `PaginationIndicator`（`:59-71`）：
  - 高 40dp（`:62`），`layout_weight=1`，默认 gone（`:64`）。
  - `number_tip_count=5`，`rect_size=30dp`，`text_size=14sp`（`:65-70`）。
  - 文案：`pagination_count` = "共"，`pagination_page_and_item` = "条/页"（`values-zh-rCN/strings.xml:950-951`）。
  - 颜色：选中 `drawableColorThemePrimary`，未选中 `drawableColorSecondary`（`:69, 71`）。
- 是否显示：`DownloadPaginationController.updatePaginationIndicator`，条目数 ≥ 500 且开启分页时显示，否则 gone（`java/com/hippo/ehviewer/ui/scene/download/part/DownloadPaginationController.kt:101-110`，阈值 `:51`）。分页切片计算使用 `> 500`（`:87, 191`）。
- 分页开关默认开（`java/com/hippo/ehviewer/Settings.java:1504`，`IS_DOWNLOAD_LIST_PAGINATION = true`）。
- 每页条数可选 50 / 100 / 200 / 300 / 500（`DownloadPaginationController.kt:53`）。
- FastScroller（`scene_download.xml:74-82`）：宽 30dp，高 match_parent，靠右，`paddingStart=20dp`，`paddingEnd=4dp`，上下内边距 8dp。
  - 绑定 `RecyclerView` 与 `HandlerDrawable`，颜色 `widgetColorThemeAccent`（`DownloadsScene.java:544-550`）。
  - 拖动时锁右抽屉（`DownloadsScene.java:753-756`）。

### B5 FAB 集群

布局 `scene_download.xml:96-159`。内边距：右 `corner_fab_margin_download_right` = 3dp（`scene_download.xml:100`，值见 `res/values/dimens.xml:123`）；下 `corner_fab_margin_download_bottom` = 70dp（`:101`，`values/dimens.xml:122`）。

XML 中 7 个 secondary 全部没有 `visibility` 属性（`:103-151`），且代码中没有任何 `setSecondaryFabVisibilityAt` 调用。因此 7 个 mini FAB 在普通与选择模式下都可见。

| 索引 | 图标 | 动作（`DownloadBatchActions.kt` 行号） |
|---|---|---|
| 0 | `v_check_all_dark_x24` (`scene_download.xml:103-108`) | 全选（`:86`，`recyclerView.checkAll()`） |
| 1 | `v_play_dark_x24` (`:110-115`) | 启动所选（`:118-129`，`DownloadService.ACTION_START_RANGE`） |
| 2 | `v_pause_dark_x24` (`:117-122`) | 停止所选（`:131-141`，`stopRangeDownload`） |
| 3 | `v_delete_dark_x24` (`:124-129`) | 删除所选（`:143-163`，确认框） |
| 4 | `v_folder_move_dark_x24` (`:131-136`) | 移动到标签（`:165-187`） |
| 5 | `v_random_dark_x24`，`scaleX=-1` (`:138-144`，镜像于 :141) | 随机打开一条（`:189-195`，`viewRandom` 在 `:235-246`） |
| 6 | `v_mobile_hand_left_off_x24`（默认） (`:146-151`) | 切换拖拽下载（`:197`，`:202-217`）；图标由 `DRAG_ENABLE` 决定 (`DownloadsScene.java:560-565`) |
| 主 | `AddDeleteDrawable` (`:153-157`) | 见下 |

- 主 FAB：选择模式中点击则退出选择模式；否则进入选择模式，并 `return`（`DownloadsScene.java:861-869`）。只有 `mRecyclerView` 为空时才会到达 `view.toggle()`（`:870`）。
- `onExpand`：展开时锁左右抽屉并切换为删除态；收起时解锁并切回 "+"（`DownloadsScene.java:842-858`）。
- `setupFabLayout`：`setAutoCancel(false)`（`:555`），添加到 snack 层（`:566`）。
- 拖拽开关：`DRAG_ENABLE` 初值来自 `Settings.getDragDownloadGallery()`（`part/DownloadAdapter.kt:108`），默认 false（`java/com/hippo/ehviewer/Settings.java:1529`）。

### B6 右侧抽屉（下载标签）

- 抽屉内容：`bookmarks_draw.xml`（`DownloadLabelDraw.java:46`）。顶部 Toolbar（`res/layout/bookmarks_draw.xml`，SpinKit 进度图标，`:17-23`）、列表 `ListView`（`list_view`，`:43-46`）、空提示 `tip`（默认 gone，`:36-41`）。
- Toolbar 标题：`download_labels` = "下载标签"（`DownloadLabelDraw.java:51`，`values-zh-rCN/strings.xml:378`）。
- 抽屉菜单 `res/menu/drawer_download.xml`，由 `DownloadLabelDraw.java:52` 载入：
  - `action_default_download_label`：图标 `v_download_box_dark_x24`，always（`:22-26`）。点击弹窗 "默认下载标签"（`values-zh-rCN/strings.xml:412`），选项 "让我选择"（`:786`）、"默认"（`:376`）及各标签（`DownloadLabelDraw.java:59-86`）。
  - `action_settings`：图标 `v_settings_dark_x24`，ifRoom（`:28-32`）。点击打开 `DownloadLabelsScene`（`DownloadLabelDraw.java:56-57`）。
- 列表行：`R.layout.item_download_label_list`（`DownloadLabelDraw.java:117`）。
  - 布局：`text1`（标签名）与 `text2`（数量）（`res/layout/item_download_label_list.xml:9, 19`），字体 `textAppearanceListItemSmall`，`text2` 高度 `listPreferredItemHeightSmall`（`:19-26`）。
  - 数量来源：默认标签为默认列表条数，其它为 `getLabelCount(label)`（`DownloadLabelDraw.java:107-113`）。
- 点击标签（`DownloadLabelDraw.java:119-135`）：切换 `mLabel` 并 `updateForLabel()`。若搜索中则 Toast "正在搜索请稍候"（`values-zh-rCN/strings.xml:414`，`DownloadLabelDraw.java:121-122`）；守卫条件未逐行核对。
- 标签编辑页 `DownloadLabelsScene`（`java/com/hippo/ehviewer/ui/scene/download/DownloadLabelsScene.java`）：
  - 布局 `scene_label_list.xml`（`:88`），标题 `download_labels`（`:126`）。
  - 菜单 `scene_download_label`：`action_add`，图标 `v_plus_dark_x24`，always，标题 "添加"（`res/menu/scene_download_label.xml:22-26`，`values-zh-rCN/strings.xml:419`）。
  - 对话框：新建 "新标签"（`values-zh-rCN/strings.xml:420`，`DownloadLabelsScene.java:164`）；重命名 "重命名标签"（`:424`，`:303`）；删除 "删除标签"（`:425`，`:310`）。
  - 行布局 `item_download_label.xml`，行点击细节未追踪。

### B7 下载列表项

布局 `res/layout/item_download.xml`（根卡片 `CardView.Reactive`，外边距 2dp，`:18-24`）。绑定 `part/DownloadAdapter.kt`，列表行类型 `DownloadHolder`（`:756-797`）。

- 缩略图 `FixedThumb`：XML 宽高为 `gallery_list_thumb_*`（`item_download.xml:34-40`，但被覆盖）。运行时：高 = `item_gallery_list_thumb_height.xml` 在宽 1024px 下测得的高，宽 = 高 × 2 / 3（`DownloadAdapter.kt:145-148`，写入 `:160-166`）。
  - 测量布局：标题 `CardTitle` 2 行（`item_gallery_list_thumb_height.xml:24-29`）、上传者 `CardMessage` 1 行（`:31-36`）、评分（`:38-41`）、分类（`:43-56`）。卡片高度随之变化。
- 标题 `title`：样式 `CardTitle`，左右 8dp，上 4dp（`item_download.xml:43-52`）。导入的压缩包前缀 "📦"，本地相册前缀 "📁"（`DownloadAdapter.kt:183-187`）。
- 上传者 `uploader`：`CardMessage`，上 2dp（`item_download.xml:54-61`）。
- 评分 `rating`：`SimpleRatingView`，上 2dp（`:63-69`）。导入项固定 5 星（`DownloadAdapter.kt:210-212`）。
- 分类 `category`：`CardMessage`，白字全大写，左右内边距 8dp、上下 2dp，下边距 8dp（`item_download.xml:71-84`）。
- 阅读进度 `read_progress`：样式 `ReadProgress`（14sp，`styles.xml:117-127`），位于分类右侧，文字 "起始页/总页数"（`item_download.xml:86-98`，`DownloadAdapter.kt:218-224`）。
- 操作区 `actions`：右下 FrameLayout，右内边距 8dp（`item_download.xml:100-106`）。
  - 启动 `start`：40×40dp，内边距 8dp，右边距 8dp，图标 `v_play_x24`（`:108-114`）。
  - 停止 `stop`：40×40dp，内边距 8dp，图标 `v_pause_x24`（`:116-121`）。
  - 显隐：等待中或下载中显示停止，否则显示启动（`DownloadAdapter.kt:322-328`）。
- 状态文字 `state`：右对齐，上方，右内边距 16dp，颜色 `textColorThemeAccent`（`item_download.xml:125-133`）。
  - 已完成：`download_state_finish` = "已完成"（`values-zh-rCN/strings.xml:361`，`DownloadAdapter.kt:305-309`）。
  - 未启动：`download_state_none` = "未启动"（`:355`，`:282-286`）。
  - 等待中：`download_state_wait` = "等待中"（`:356`，`:288-292`）。
  - 失败：`download_state_failed` = "失败"（`:359`）；若 `legacy > 0` 则 `download_state_failed_2` = "%d 未完成"（`:360`，`DownloadAdapter.kt:295-303`）。
  - 下载中：走 `bindProgress`（`DownloadAdapter.kt:294`，`:334-367`）。该分支是否设置状态文字未核对。
- 进度条 `progress_bar`：水平，宽 match_parent，右边距 8dp，位于操作区上方（`item_download.xml:135-143`）。下载中可见，其它隐藏（`DownloadAdapter.kt:338-340`）。
- 百分比 `percent`：12sp（`text_super_small`，`values/dimens.xml:36`），位于进度条上方，内容为 "已完成/总数"（`item_download.xml:145-151`，`DownloadAdapter.kt:352-357`）。总数未知时为不定进度。
- 速度 `speed`：12sp，右对齐，右边距 8dp，位于进度条上方（`item_download.xml:153-160`）。格式 `humanReadableByteCount(speed)` + "/S"（`DownloadAdapter.kt:360-364`）。
- 点击缩略图：导入的压缩包或本地相册弹出信息框（标题 "本地导入信息"，`values-zh-rCN/strings.xml:998`，`DownloadAdapter.kt:815-825`）；普通下载打开 `GalleryDetailScene`，动作 `ACTION_DOWNLOAD_GALLERY_INFO`，带缩略图过渡（`DownloadAdapter.kt:826-840`）。
- 点击启动 / 停止：启动发送 `DownloadService.ACTION_START`；停止调用 `stopDownload(gid)`（`DownloadAdapter.kt:841-850`）。
- 列表行点击（非选择模式）：打开 `GalleryActivity`（`DownloadsScene.java:770-790`）。
- 列表间距：`MarginItemDecoration(interval=gallery_list_interval, paddingH=gallery_list_margin_h, paddingV=gallery_list_margin_v)`（`DownloadsScene.java:520-525`）；数值见 D 节。
- 列表布局：`AutoStaggeredGridLayoutManager(0, VERTICAL)`，列宽 `Settings.getDetailSizeResId()`（`DownloadsScene.java:490-492`；列宽值见 D 节）。
- 项目动画：`DraggableItemAnimator`（`DownloadsScene.java:495-496`），拖拽排序由 `DownloadAdapter.kt:369-437` 处理。

### B8 选择模式

- 进入：长按行（`DownloadsScene.java:828-840`），或主 FAB（`:861-871`）。
- 选择模式下左右抽屉锁定（`DownloadsScene.java:754-756`）。退出时解锁（`:760-762`）。
- 返回键：选择模式下先退出选择模式（`DownloadsScene.java:745-746`）。
- 动作全部在 FAB 集群（B5 中 0-6 项）。
- 删除确认框：标题 "移除下载项"（`values-zh-rCN/strings.xml:370`），正文 "从下载列表移除 %d 项？"（`:372`），复选框 "删除图片文件"（`:373`，默认值 `Settings.getRemoveImageFiles()`，`DownloadBatchActions.kt:148-156`）。
- 移动对话框：标题 "移动"（`values-zh-rCN/strings.xml:377`），列表为默认标签与各标签（`DownloadBatchActions.kt:170-186`）。
- 选中态视觉：`DownloadAdapter` 中未找到选中态绘制，由 `MyEasyRecyclerView` choice 模式处理。

### B9 空状态、搜索、加载

- 空状态：`tip` 文字 "这里是下载项目"（`values-zh-rCN/strings.xml:354`，`scene_download.xml:86-94`）。宽 228dp（`:89`），`drawablePadding=16dp`（`:92`），样式 `TextAppearance.AppCompat.Medium`（`:88`）。大图标 `big_download`（`DownloadsScene.java:380-382`）。
- 切换：列表为空或为 null 时显示 tip（`DownloadsScene.java:720-726`）。
- 加载：`download_progress_view`（`ProgressView`，默认 gone，`scene_download.xml:35-41`）。搜索中显示，结束后隐藏（`DownloadsScene.java:1175-1179`）。
- 搜索失败 Toast "搜索失败，请尝试重启软件"（`values-zh-rCN/strings.xml:415`，`DownloadsScene.java:1200`）。
- 搜索对话框：`download_search_dialog.xml`，内含 `SearchBar`；对话框消息 "搜索画廊"（`values-zh-rCN/strings.xml:398`），取消/确定（`DownloadSearchController.java:102-137`）。
- "重置阅读进度"：确认框 "重置所有已下载画廊的阅读进度？"（`values-zh-rCN/strings.xml:400`），完成后 Toast "阅读进度重置完毕"（`values-zh-rCN/strings.xml:402`，`DownloadsScene.java:632-652`）。

## C. 历史 HistoryScene

布局：`res/layout/scene_history.xml`。菜单：`res/menu/scene_history.xml`。代码：`java/com/hippo/ehviewer/ui/scene/history/HistoryScene.java`。

### C1 Toolbar 与清空

- 标题：`history` = "历史"（`HistoryScene.java:164`，`values-zh-rCN/strings.xml:31`）。
- 导航图标：`v_arrow_left_dark_x24`（`HistoryScene.java:165`），点击为返回（`:210-212`）。
- 菜单 `res/menu/scene_history.xml:22-26`：`action_clear_all`，图标 `v_clear_all_dark_x24`，always，标题 "全部清除"（`values-zh-rCN/strings.xml:430`）。
- 点击 → 确认框（`HistoryScene.java:219-235`）：
  - 正文 "清除所有阅读历史？"（`values-zh-rCN/strings.xml:431`）。
  - 确定按钮 "全部清除"（`:430`）。
  - 只设置了正按钮，代码中没有设置取消按钮。
  - 确认后执行 `EhDB.clearHistoryInfo()`、刷新列表并更新空态（`HistoryScene.java:225-232`）。
  - 历史页代码中未找到选择（多选）模式：除 `HistoryScene.java:239` 一条注释外，没有 choice 模式调用。

### C2 列表项：是否复用画廊列表项

- 是。`item_history.xml` 只包含一个 `<include layout="@layout/item_gallery_list" android:id="@+id/card"/>`（`res/layout/item_history.xml:23-25`）。因此外观与画廊列表项相同（A5 中的结构，包括卡片、缩略图、标题、上传者、分类、评分、发布时间、语言和页数位置）。
- 与画廊列表项的差别：
  - 缩略图尺寸同样由运行时测量覆盖：高 = `item_gallery_list_thumb_height` 测量值，宽 = 高 × 2 / 3（`HistoryScene.java:339-346`，写入 `:359-364`）。
  - 绑定字段较少：只绑定 `card`、`thumb`、`title`、`uploader`、`rating`、`category`、`posted`、`simple_language`（`HistoryScene.java:316-323`，绑定 `:370-387`）。`pages`、`downloaded`、`favourited` 不由历史页绑定（这些在 `GalleryAdapter` 中绑定，见 A5）。
- 布局管理器：`AutoStaggeredGridLayoutManager(0, VERTICAL)`，列宽 `Settings.getDetailSizeResId()`（`HistoryScene.java:131-135`）。策略 `STRATEGY_MIN_SIZE`（`:134`）。所以历史页可能为多列，取决于屏幕宽度与列宽。
- 列表间距：`MarginItemDecoration(gallery_list_interval, gallery_list_margin_h, gallery_list_margin_v)`（`HistoryScene.java:141-145`）。
- 项目动画：`SwipeDismissItemAnimator`，不支持 change 动画（`HistoryScene.java:128-130`）。
- 点击行：打开 `GalleryDetailScene`，带缩略图过渡（`HistoryScene.java:256-271`）。

### C3 长按与左滑

- 长按（`HistoryScene.java:274-300`）：弹出列表对话框，标题为 `EhUtils.getSuitableTitle(gi)`，选项来自 `gallery_list_menu_entries`（`res/values/arrays.xml:324-327`）：
  - 下载 `download` = "下载"（`values-zh-rCN/strings.xml:241`）→ `CommonOperations.startDownload`。
  - 收藏 `add_to_favourites` = "收藏"（`values-zh-rCN/strings.xml:209`）→ `CommonOperations.addToFavorites`（成功提示 "已添加至收藏"，`values-zh-rCN/strings.xml:272`，`HistoryScene.java:456`；失败 "添加收藏失败"，`values-zh-rCN/strings.xml:274`，`HistoryScene.java:461`）。
- 左滑（`HistoryScene.java:402-420`）：
  - 只允许向左滑（`REACTION_CAN_SWIPE_LEFT`，`:402-404`）。
  - 滑动成功：执行 `SwipeResultActionClear`，删除这一条历史（`EhDB.deleteHistoryInfo(info)`，`:425-445`），然后刷新列表并更新空态（`:441-444`）。
  - 没有确认框，没有撤销。
  - 取消或右滑：恢复（`:417-419`）。
- 右滑/撤销按钮 UI：未找到（只有 `SwipeResultActionDefault`）。

### C4 空状态

- 布局 `scene_history.xml:45-53`：tip 宽 228dp（`:47`），`drawablePadding=16dp`（`:51`），文字 `no_history`（`:52`，`values-zh-rCN/strings.xml:429` = "这里是阅读历史"），样式 `TextAppearance.AppCompat.Medium`（`:53`）。
- 图标：`big_history`（`HistoryScene.java:116-118`）。
- 切换：`updateView` 在条目数为 0 时显示 tip（`HistoryScene.java:197-207`）。

## D. 尺寸汇总（phone 基准，默认限定符）

| 名称 | 值 | 来源 |
|---|---|---|
| gallery_list_thumb_height | 120dp | `res/values/dimens.xml:43` |
| gallery_list_thumb_width | 80dp | `res/values/dimens.xml:44`（运行时覆盖，见 A5/B7/C2） |
| gallery_list_interval | 0dp | `res/values/dimens.xml:46` |
| gallery_list_margin_h | 4dp | `res/values/dimens.xml:48` |
| gallery_list_margin_v | 4dp | `res/values/dimens.xml:50` |
| gallery_list_column_width_long | 480dp | `res/values/dimens.xml:67`（默认列宽） |
| gallery_list_column_width_short | 320dp | `res/values/dimens.xml:68`（`detail_size=1`） |
| gallery_search_bar_margin_h | 6dp | `res/values/dimens.xml:60` |
| gallery_search_bar_margin_v | 8dp | `res/values/dimens.xml:62` |
| gallery_padding_top_search_bar | 64dp | `res/values/dimens.xml:64`（收藏页快速滚动条顶部内边距，`FavoritesScene.kt:267, 289-294`） |
| corner_fab_margin | 16dp | `res/values/dimens.xml:121` |
| corner_fab_margin_download_right | 3dp | `res/values/dimens.xml:123` |
| corner_fab_margin_download_bottom | 70dp | `res/values/dimens.xml:122` |
| fab_size | 56dp | `res/values/dimens.xml:114`（主按钮，应用未覆盖样式，像素由库决定） |
| text_super_small | 12sp | `res/values/dimens.xml:36` |
| text_small | 14sp | `res/values/dimens.xml:35` |
| text_little_small | 16sp | `res/values/dimens.xml:34` |
| text_little_large | 20sp | `res/values/dimens.xml:32` |

样式（`res/values/styles.xml`）：

| 样式 | 定义 | 数值 |
|---|---|---|
| CardView.Normal | `:212-220` | 圆角 2dp，阴影 2dp，内容内边距 0 |
| CardView.Reactive | `:222-224` | 继承 Normal，背景 `contentColorReactive` |
| TextAppearance.CardTitle / CardTitle | `:45-55` | 16sp，最多 2 行，省略 end |
| TextAppearance.CardMessage / CardMessage | `:98-108` | 14sp，单行 |
| TextAppearance.ReadProgress / ReadProgress | `:117-127` | 14sp，单行 |

## E. 平板与横屏覆盖

限定符目录（`res/`）：`layout-land`、`layout-v21`、`values-land`、`values-large`、`values-sw600dp`、`values-sw720dp`、`values-sw720dp-land`、`values-sw720dp-w1280dp`。

- 布局：没有 `layout-sw600dp`、`layout-sw720dp`。`layout-land` 只有 `activity_set_security.xml`。因此三个屏幕的布局在平板与横屏上没有覆盖（未找到）。
- `values-sw600dp/dimens.xml`（`res/values-sw600dp/dimens.xml:20-36`）：
  - `gallery_list_interval` = 4dp（`:24`，原 0dp）。
  - `gallery_list_margin_h` = 20dp（`:26`，原 4dp）。
  - `gallery_grid_margin_h` = 20dp（`:28`）。
  - `gallery_search_bar_margin_h` = 20dp（`:31`）。
  - `search_layout_interval` = 4dp、`search_layout_margin_h` = 20dp（`:34-36`）。
  - 影响：下载页与历史页的列表左右内边距（20dp）和行间距（4dp）；收藏页搜索框左右边距（20dp）。
- `values-sw720dp-land/dimens.xml`（`:21-29`）：`gallery_list_margin_h` = 76dp，`gallery_grid_margin_h` = 76dp，`gallery_search_bar_margin_h` = 76dp，`search_layout_margin_h` = 76dp。影响同上，横屏大屏时更宽的留白。
- `values-sw720dp/dimens.xml`：没有任何 `<dimen>` 条目，因此无覆盖。
- `values-land`、`values-large`、`values-sw720dp-w1280dp`：只覆盖 `preference_widget_width`，与三个屏幕无关。
- 列宽（`gallery_list_column_width_*`）未被平板限定符覆盖。在宽屏上，下载页与历史页的 `AutoStaggeredGridLayoutManager` 会按列宽计算列数（默认列宽 480dp，`detail_size=1` 时 320dp），因此列数随宽度增加（`DownloadsScene.java:490-492`，`HistoryScene.java:131-135`）。列数的具体计算在 AndroidX 库中，本次未核实。
- 抽屉宽度（`drawer_max_width` = 280dp，`res/values/dimens.xml:23`）属于 shell，见 shell.md。

## F. 未找到 / 待确认项

- 收藏页 "全部" 行：未找到（右侧抽屉第 1 行是 "云端收藏"）。
- 收藏/下载/历史列表选中态视觉（背景、勾选图标）：应用代码中未找到，由 `EasyRecyclerView` 的 choice 模式处理。
- 收藏页分页指示器（`PaginationIndicator`）：未找到。收藏页用跳页对话框代替。
- 下载分类 Spinner 的可见状态：代码中未找到将其设为可见的逻辑。
- 下载标签编辑页的行点击与删除/重命名入口的精确条件：未逐行核对（`DownloadLabelsScene.java` 仅核对到对话框位置）。
- 收藏排序对话框（`FavoriteListSortDialog`）的选项与布局：未追踪，入口见 `FavoritesScene.kt:854-865`。
- 历史页左滑的撤销/确认：未找到。
- 布局 `layout-sw600dp` 与 `layout-sw720dp`：不存在。
- 注意：`scene_download.xml:26` 的 `layout_marginVertical="3.dp"` 不是标准 dimension 字面量，未验证其解析结果。
