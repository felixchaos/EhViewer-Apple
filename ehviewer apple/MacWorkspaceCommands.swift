#if os(macOS)
import SwiftUI

/// Menus address the key scene, not all mounted workspaces. A retained
/// workspace exposes no actions while hidden or covered by a shell overlay.
struct MacTabCommands {
    let select: (MainTab) -> Void
}

/// Closure captures the stable window/layer state, not a snapshot of its
/// enabled flag. Compare by ownership so incidental shell redraws do not
/// invalidate the environment of every retained tab.
struct MacWorkspaceCommandGate: Equatable {
    let workspaceID: UUID?
    var tab: MainTab? = nil
    let allows: () -> Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.workspaceID == rhs.workspaceID && lhs.tab == rhs.tab
    }
}

struct MacGalleryCommands {
    let download: (() -> Void)?
    let favorite: (() -> Void)?
}

struct MacBrowseCommands {
    let refresh: () -> Void
    let search: (() -> Void)?
}

struct MacReaderCommands {
    let previous: (() -> Void)?
    let next: (() -> Void)?
    let close: () -> Void
}

extension FocusedValues {
    @Entry var ehMacTabCommands: MacTabCommands?
    @Entry var ehMacBrowseCommands: MacBrowseCommands?
    @Entry var ehMacGalleryCommands: MacGalleryCommands?
    @Entry var ehMacReaderCommands: MacReaderCommands?
}

extension EnvironmentValues {
    @Entry var ehMacWorkspaceCommandGate = MacWorkspaceCommandGate(workspaceID: nil, allows: { true })
}

struct MacWorkspaceCommands: Commands {
    @FocusedValue(\.ehMacTabCommands) private var tabs
    @FocusedValue(\.ehMacBrowseCommands) private var browse
    @FocusedValue(\.ehMacGalleryCommands) private var gallery
    @FocusedValue(\.ehMacReaderCommands) private var reader

    var body: some Commands {
        // Keep WindowGroup's native New Window and the system fullscreen item.
        SidebarCommands()
        CommandMenu("浏览") {
            tabButton("首页", .home, "1")
            tabButton("热门", .popular, "2")
            tabButton("排行榜", .toplist, "3")
            tabButton("收藏", .favorites, "4")
            Divider()
            Button("刷新") { browse?.refresh() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(reader != nil || browse == nil)
            Button("搜索") { browse?.search?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(reader != nil || browse?.search == nil)
        }
        CommandMenu("画廊") {
            Button("下载") { gallery?.download?() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(reader != nil || gallery?.download == nil)
            Button("收藏") { gallery?.favorite?() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(reader != nil || gallery?.favorite == nil)
        }
        CommandMenu("阅读") {
            // Reader-local onKeyPress handles physical keys (including RTL)
            // without claiming arrows/Space/Escape in other windows or fields.
            Button("上一页") { reader?.previous?() }
                .disabled(reader?.previous == nil)
            Button("下一页") { reader?.next?() }
                .disabled(reader?.next == nil)
            Divider()
            Button("退出阅读") { reader?.close() }
                .disabled(reader == nil)
        }
    }

    private func tabButton(_ title: LocalizedStringKey, _ tab: MainTab, _ key: KeyEquivalent) -> some View {
        Button(title) { tabs?.select(tab) }
            .keyboardShortcut(key, modifiers: .command)
            .disabled(reader != nil || tabs == nil)
    }
}
#endif
