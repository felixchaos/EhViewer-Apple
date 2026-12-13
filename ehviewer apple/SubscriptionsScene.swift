//
//  SubscriptionsScene.swift
//  ehviewer apple
//
//  Android SubscriptionsScene (标签栏), which the settings action of the list drawer's 订阅
//  page opens (SubscriptionDraw.seeDetailPage): a Toolbar scene with the back arrow and one
//  item_subscription row per my-tags entry: the delete icon, the tag's name centred (Chinese
//  while tag translation is on, UserTag.getName), and an eye for watched or a struck eye for
//  hidden. Delete asks 删除标签 with OK only; the list waits under the ProgressView while the
//  site removes it. With no tag it shows the big_search tip 这里是书签栏 (no_quick_search).
//  The rows come from the same SubscriptionTagStore as 我的标签 and the drawer.
//

import SwiftUI
import EhModels
import EhSettings

struct SubscriptionsScene: View {
    private let store = SubscriptionTagStore.shared
    @State private var pendingDeletion: UserTag?

    var body: some View {
        let scope = store.scope
        let snapshot = store.snapshot
        content(snapshot)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(EhColor.windowBackground)
            .ehPushedPageHeader("标签栏")
            .ehWindowOverlay(isPresented: pendingDeletion != nil) {
                if let tag = pendingDeletion { deleteDialog(tag, in: scope) }
            }
    }

    @ViewBuilder
    private func content(_ snapshot: SubscriptionTagStore.Snapshot) -> some View {
        if snapshot.isMutating {
            // scene_label_progress: the list goes INVISIBLE under the centred ProgressView.
            EhProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("正在删除标签")
                .accessibilityIdentifier("subscriptions-progress")
        } else if let rows = snapshot.rows, !rows.isEmpty {
            let translates = AppSettings.shared.showTagTranslations
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { tag in row(tag, translates: translates) }
                }
                // EasyRecyclerView: keyline_margin padding, not clipped.
                .padding(16)
            }
            .accessibilityIdentifier("subscriptions-list")
        } else {
            EhTip(drawable: "big_search", text: "这里是书签栏", drawablePadding: 16,
                  identifier: "subscriptions-empty")
        }
    }

    /// item_subscription: delete (48dp), the label (16sp, centred, one line), the eye (48dp),
    /// a divider, all on `contentColorPrimary`.
    private func row(_ tag: UserTag, translates: Bool) -> some View {
        let name = TagTranslationUtil.displayName(tag.tagName, translates: translates)
        return HStack(spacing: 0) {
            Button { pendingDeletion = tag } label: {
                EhDrawableIcon("v_delete_x24")
                    .foregroundStyle(EhColor.drawablePrimary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("删除 \(name)")
            .accessibilityIdentifier("subscriptions-delete-\(tag.id)")
            Text(name)
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityIdentifier("subscriptions-label-\(tag.id)")
            // onBindViewHolder sets the struck eye for hidden, then the eye for watched.
            Group {
                if tag.watched {
                    EhDrawableIcon("ic_baseline_visibility_24").accessibilityLabel("订阅")
                } else if tag.hidden {
                    EhDrawableIcon("ic_baseline_visibility_off_24").accessibilityLabel("排除")
                }
            }
            .foregroundStyle(EhColor.drawablePrimary)
            .frame(width: 48, height: 48)
        }
        .background(EhColor.card)
        .overlay(alignment: .bottom) {
            Rectangle().fill(EhColor.divider).frame(height: 1).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscriptions-row-\(tag.id)")
    }

    /// SubscriptionHolder.onClick: 删除标签 / 删除“<tagName>”？ with OK only (a tap outside cancels).
    private func deleteDialog(_ tag: UserTag, in scope: SubscriptionTagStore.Scope) -> some View {
        EhMessageDialog(title: "删除标签", message: "删除“\(tag.tagName)”？",
                        identifier: "subscriptions-delete-dialog",
                        buttons: [EhDialogButton("确定", identifier: "subscriptions-delete-confirm") {
                            pendingDeletion = nil
                            Task {
                                if await store.remove([tag], in: scope) == .failed {
                                    EhToast.failure(store.snapshot.operationError ?? "修改订阅标签失败")
                                }
                            }
                        }],
                        onCancel: { pendingDeletion = nil })
    }
}
