//
//  SettingsBlacklistView.swift
//  ehviewer apple
//
//  Android BlackListActivity (activity_blacklist.xml, item_blacklist.xml,
//  item_blacklist_header.xml, menu/activity_blick_list.xml): the 评论黑名单 the EH page
//  opens. A Toolbar titled 黑名单 with 添加 and 提示, a list padded 16 with a 用户ID
//  header over one row per blocked commenter (delete icon, name), or the big_filter tip
//  这里是黑名单 when it is empty. 添加 opens dialog_add_blacklist; the delete icon asks
//  取消屏蔽用户“…”？.
//

import SwiftUI
import EhDatabase

struct SettingsBlacklistView: View {
    var body: some View {
        // Its own window layer, so the dialogs below find a presenter wherever it is pushed.
        SettingsBlacklistScreen()
            .ehWindowOverlayHost()
    }
}

private struct SettingsBlacklistScreen: View {
    @State private var entries = CommentBlacklist.entries()
    @State private var showsAdd = false
    @Environment(\.ehDialogs) private var dialogs
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var keylineMargin: CGFloat { horizontalSizeClass == .regular ? 24 : 16 }
    #else
    private let keylineMargin: CGFloat = 24
    #endif

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // menu/activity_blick_list.xml: 添加 `always`, 提示 `ifRoom`; the narrowest window
            // (two action slots) still has room for both, so neither reaches an overflow menu.
            .ehPushedPageHeader("黑名单") {
                Button { showsAdd = true } label: { EhDrawableIcon("v_plus_dark_x24") }
                    .accessibilityLabel("添加")
                    .accessibilityIdentifier("blacklist-add")
                Button(action: showTip) { EhDrawableIcon("v_info_outline_dark_x24") }
                    .accessibilityLabel("提示")
                    .accessibilityIdentifier("blacklist-tip")
            }
            .ehWindowOverlay(isPresented: showsAdd) {
                SettingsAddBlacklistDialog(onClose: {
                    showsAdd = false
                    entries = CommentBlacklist.entries()
                })
            }
            .background(EhColor.windowBackground.ignoresSafeArea())
    }

    @ViewBuilder
    private var content: some View {
        if entries.isEmpty {
            EhTip(drawable: "big_filter", text: "这里是黑名单", drawablePadding: 16, identifier: "blacklist-empty")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // item_blacklist_header: TextAppearance.AppCompat.Title, padding 8.
                    Text("用户ID")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(EhColor.textPrimary)
                        .padding(8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        row(entry)
                    }
                }
                // keyline_margin: 16dp, 24dp at sw600dp.
                .padding(keylineMargin)
            }
        }
    }

    /// item_blacklist: a 48dp delete icon, the name 48 high at 16sp, a 1dp divider under it.
    private func row(_ entry: BlackListRecord) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { confirmDelete(entry) } label: {
                    EhDrawableIcon("v_delete_x24")
                        .foregroundStyle(EhColor.drawablePrimary)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除")
                .accessibilityIdentifier("blacklist-delete-\(entry.badgayname)")
                Text(entry.badgayname)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .accessibilityIdentifier("blacklist-row-\(entry.badgayname)")
            }
            EhColor.divider.frame(height: 1)
        }
        .background(EhColor.card)
    }

    /// The 提示 action: an untitled-button AlertDialog with 黑名单 and blacklist_tip.
    private func showTip() {
        dialogs?.present(EhMessageDialog(
            title: "黑名单",
            message: "该屏蔽系统会在 EHentai 网站评论系统的基础上继续屏蔽评论。\n\n评论者屏蔽项：排除该评论者上传的评论。这会使加载画廊列表花费更多时间。",
            buttons: []
        ))
    }

    private func confirmDelete(_ entry: BlackListRecord) {
        dialogs?.present(EhMessageDialog(
            message: "取消屏蔽用户“\(entry.badgayname)”？",
            buttons: [EhDialogButton("删除", identifier: "blacklist-delete-confirm") {
                do { try CommentBlacklist.unblock(entry) } catch { EhToast.failure("删除失败") }
                entries = CommentBlacklist.entries()
            }]
        ))
    }
}

/// dialog_add_blacklist: the 屏蔽用户 spinner (its one entry, 用户ID) over the 屏蔽用户 text
/// field, and 添加, which keeps the dialog open with 文本为空 until a name is typed.
private struct SettingsAddBlacklistDialog: View {
    let onClose: () -> Void
    @State private var mode = 0
    @State private var name = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        EhAlertDialog(title: "添加屏蔽用户", identifier: "blacklist-add-dialog",
                      buttons: [EhDialogButton("添加", identifier: "blacklist-add-confirm", dismisses: false) { add() }],
                      onCancel: onClose) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("屏蔽用户")
                        .font(.system(size: 12))
                        .foregroundStyle(EhColor.textSecondary)
                        .accessibilityHidden(true)
                    EhSpinner(options: [(value: 0, title: "用户ID")], selection: $mode,
                              identifier: "blacklist-add-mode", label: "屏蔽用户")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                EhDialogTextField(hint: "屏蔽用户", text: $name, error: error,
                                  identifier: "blacklist-add-text", focused: $focused, onSubmit: add)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.bottom, 8)
        }
        .onAppear { focused = true }
    }

    private func add() {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            error = "文本为空"
            return
        }
        error = nil
        do {
            try CommentBlacklist.block(user: text)
            onClose()
        } catch {
            EhToast.failure("添加失败")
        }
    }
}
