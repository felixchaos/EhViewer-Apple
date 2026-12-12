//
//  MyTagsView.swift
//  ehviewer apple
//
//  我的标签 (订阅标签管理) — 对齐 Android MyTagsActivity
//
//  接口 (getWatchedList / addTag / deleteWatchedTag) 和解析器早就写好了，
//  之前设置页里那一项只是用浏览器打开网页。这里换成原生页面。
//

import SwiftUI
import EhModels
import EhSettings

struct MyTagsView: View {
    private let store = SubscriptionTagStore.shared
    @State private var showAddSheet = false
    @State private var pickerScope: SubscriptionTagStore.Scope?

    var body: some View {
        let current = store.scope
        let snapshot = store.snapshot
        VStack(spacing: 0) {
            if snapshot.rows != nil, let message = snapshot.operationError ?? snapshot.loadError {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ehPreferenceInset(.horizontal)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("my-tags-operation-error")
                EhPreferenceDivider()
            }
            if let rows = snapshot.rows, !rows.isEmpty {
                list(rows, in: current, snapshot: snapshot)
            } else if snapshot.rows == nil, let message = snapshot.operationError ?? snapshot.loadError {
                // ContentLayout's error tip: the sad pandroid over the message; a tap retries.
                EhTip(text: message, identifier: "my-tags-error") {
                    Task { await store.refresh(in: current, force: true) }
                }
            } else if snapshot.rows == nil {
                // activity_my_tags.xml's ProgressView, centred.
                EhProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在读取订阅标签")
            } else {
                EhTip(text: "订阅内容为空", identifier: "my-tags-empty")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground)
        // MyTagsActivity's Toolbar (it has no menu: its page is the site's own). The iOS page's
        // add action takes Android's `v_plus_dark_x24` 添加 icon.
        .ehPushedPageHeader("我的标签") {
            Button { openPicker(in: current) } label: { EhDrawableIcon("v_plus_dark_x24") }
                .accessibilityLabel("添加标签")
                .accessibilityIdentifier("my-tags-add")
                .disabled(snapshot.isMutating)
        }
        .task(id: current) { await store.refresh(in: current, force: true) }
        .refreshable { await store.refresh(in: current, force: true) }
        .ehActivity(isPresented: $showAddSheet) {
            TagSelectorView(confirmLabel: "添加标签") { keywords in
                guard let scope = pickerScope else { return }
                Task { await store.add(keywords, in: scope) }
            }
        }
        .onChange(of: current) {
            pickerScope = nil
            showAddSheet = false
        }
    }

    private func openPicker(in scope: SubscriptionTagStore.Scope) {
        pickerScope = scope
        showAddSheet = true
    }

    /// The site's my-tags table as Android rows: keyline-inset rows split by dividers, each
    /// with its weight and the 48dp delete icon of the app's other lists (黑名单, 屏蔽画廊).
    private func list(_ rows: [UserTag], in scope: SubscriptionTagStore.Scope,
                      snapshot: SubscriptionTagStore.Snapshot) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { tag in
                    row(tag, busy: snapshot.busyTagID == tag.id, disabled: snapshot.isMutating) {
                        Task { await store.remove([tag], in: scope) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("my-tags-row-\(tag.id)")
                    EhPreferenceDivider()
                }
            }
        }
    }

    private func row(_ tag: UserTag, busy: Bool, disabled: Bool, onDelete: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tag.tagName)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textPrimary)
                // The Chinese name when the tag database has one.
                if let translated = EhTagDatabase.shared.getTranslation(tag.tagName),
                   translated != tag.tagName {
                    Text(translated)
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if tag.hidden {
                Text("隐藏")
                    .font(.system(size: 12))
                    .foregroundStyle(EhColor.textSecondary)
            }
            if tag.tagWeight != 0 {
                Text(tag.tagWeight > 0 ? "+\(tag.tagWeight)" : "\(tag.tagWeight)")
                    .font(.system(size: 14))
                    .foregroundStyle(tag.tagWeight > 0 ? EhColor.textSecondary : EhColor.danger)
            }
            if busy {
                EhProgressView(size: 24).frame(width: 48, height: 48)
            } else {
                Button(action: onDelete) {
                    EhDrawableIcon("v_delete_x24")
                        .foregroundStyle(EhColor.drawablePrimary)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityLabel("删除")
                .accessibilityIdentifier("my-tags-delete-\(tag.id)")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: EhPreferenceMetrics.oneLineHeight)
    }
}
