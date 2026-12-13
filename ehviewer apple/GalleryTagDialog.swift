//
//  GalleryTagDialog.swift
//  ehviewer apple
//
//  GalleryListSceneDialog.showTagLongPressDialog, which both GalleryListScene (a tag chip of
//  the thumbnail popup) and GalleryDetailScene (a tag of the tag block) show on a long press:
//  the title is the tag (getTagCN(tag)(tag) with tag translation on), the items 查看定义 and
//  添加屏蔽项, then 复制 (neutral), 订阅 and 排除 when signed in, only 复制 for a guest.
//  添加屏蔽项 asks 屏蔽标签“%s”？ with OK only before it adds the tag filter.
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings
import EhDatabase
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct GalleryTagDialog: View {
    let fullTag: String
    let onClose: () -> Void
    @State private var confirmsFilter = false

    var body: some View {
        if confirmsFilter {
            EhMessageDialog(
                message: "屏蔽标签“\(fullTag)”？",
                identifier: "gallery-filter-dialog",
                buttons: [EhDialogButton("确定", identifier: "gallery-filter-confirm") {
                    onClose()
                    let name = SubscriptionTagStore.canonicalName(fullTag)
                    if !name.isEmpty { GalleryFilterStore.shared.addWithTip(mode: 2, text: name) }
                }],
                onCancel: onClose)
        } else {
            let signedIn = AccountProfileStore.shared.isSignedIn
            let copy = EhDialogButton("复制", identifier: "gallery-tag-copy", neutral: signedIn) {
                onClose(); copyTag()
            }
            let buttons = signedIn
                ? [copy,
                   EhDialogButton("订阅", identifier: "gallery-tag-watch") { onClose(); subscribe(hidden: false) },
                   EhDialogButton("排除", identifier: "gallery-tag-hide") { onClose(); subscribe(hidden: true) }]
                : [copy]
            EhListDialog(
                title: title,
                items: ["查看定义", "添加屏蔽项"],
                identifier: "gallery-tag-dialog",
                buttons: buttons,
                onSelect: { index in
                    if index == 1 { confirmsFilter = true; return }
                    onClose()
                    openDefinition()
                },
                onCancel: onClose)
        }
    }

    private var title: String {
        guard AppSettings.shared.showTagTranslations else { return fullTag }
        return "\(TagTranslationUtil.tagCN(fullTag))(\(fullTag))"
    }

    /// UrlOpener.openUrl(EhUrl.getTagDefinitionUrl(<tag without its namespace>)).
    private func openDefinition() {
        let tag = fullTag.split(separator: ":", maxSplits: 1).last.map(String.init) ?? fullTag
        guard let url = URL(string: EhURL.tagDefinitionUrl(tag: tag)) else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    private func copyTag() {
        #if os(iOS)
        UIPasteboard.general.string = fullTag
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullTag, forType: .string)
        #endif
        EhToast.success("标签已复制")
    }

    /// requestTag: tagname_new with tagwatch_new (订阅) or taghide_new (排除); %s成功 when the
    /// site confirms, the error's message when it does not.
    private func subscribe(hidden: Bool) {
        let name = SubscriptionTagStore.canonicalName(fullTag)
        guard !name.isEmpty else { return }
        let store = SubscriptionTagStore.shared
        let scope = store.scope
        Task {
            switch await store.add([name], in: scope, hidden: hidden) {
            case .confirmed: EhToast.success(hidden ? "排除成功" : "订阅成功")
            case .failed: EhToast.failure(store.snapshot.operationError ?? "修改订阅标签失败")
            case .busy: EhToast.failure("正在修改订阅标签")
            case .retired: break
            }
        }
    }
}

extension GalleryFilterStore {
    /// EhFilter.addFilter with the 已添加屏蔽项 tip (filter_added).
    func addWithTip(mode: Int, text: String) {
        do {
            try apply(.add(mode: mode, text: text))
            EhToast.success("已添加屏蔽项")
        } catch {
            EhToast.failure("添加屏蔽项失败")
            debugLog("[GalleryFilter] 添加屏蔽项失败: \(error)")
        }
    }
}
