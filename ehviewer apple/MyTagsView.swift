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
                Label(message, systemImage: "exclamationmark.circle")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EhSpacing.page)
                    .accessibilityIdentifier("my-tags-operation-error")
            }
            if let rows = snapshot.rows, !rows.isEmpty {
                list(rows, in: current, snapshot: snapshot)
            } else if snapshot.rows == nil, let message = snapshot.operationError ?? snapshot.loadError {
                ContentUnavailableView {
                    Label("无法加载订阅标签", systemImage: "tag.slash")
                } description: {
                    Text(message)
                } actions: {
                    Button("重试") { Task { await store.refresh(in: current, force: true) } }
                }
            } else if snapshot.rows == nil {
                ProgressView("正在读取订阅标签")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("订阅内容为空", systemImage: "tag")
                } description: {
                    Text("「订阅」显示匹配标签的新画廊。")
                } actions: {
                    Button("添加标签") { openPicker(in: current) }
                        .disabled(snapshot.isMutating)
                }
            }
        }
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
        .sheet(isPresented: $showAddSheet) {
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

    private func list(_ rows: [UserTag], in scope: SubscriptionTagStore.Scope,
                      snapshot: SubscriptionTagStore.Snapshot) -> some View {
        List {
            Section {
                ForEach(rows) { tag in
                    row(tag, busy: snapshot.busyTagID == tag.id)
                        .deleteDisabled(snapshot.isMutating)
                        .accessibilityIdentifier("my-tags-row-\(tag.id)")
                }
                .onDelete { offsets in
                    let selected = offsets.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
                    Task { await store.remove(selected, in: scope) }
                }
            } footer: {
                Text("共 \(rows.count) 个标签。左滑删除。")
            }
        }
    }

    private func row(_ tag: UserTag, busy: Bool) -> some View {
        HStack(spacing: EhSpacing.row) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    // 命名空间单独着色：订阅标签往往几十上百条，
                    // 按命名空间分辨比逐字读整串快得多
                    if let ns = namespace(of: tag.tagName) {
                        Text(ns)
                            .font(EhFont.footnote.weight(.semibold))
                            .foregroundStyle(EhColor.textThemeAccent)
                    }
                    Text(bareName(of: tag.tagName))
                        .font(EhFont.body)
                        .foregroundStyle(EhColor.textPrimary)
                }
                // 中文翻译能显示就显示 —— 光看英文标签名不好认
                if let translated = EhTagDatabase.shared.getTranslation(tag.tagName),
                   translated != tag.tagName {
                    Text(translated)
                        .font(EhFont.meta)
                        .foregroundStyle(EhColor.textSecondary)
                }
            }

            Spacer(minLength: 0)

            if busy {
                ProgressView().controlSize(.small)
            } else {
                if tag.hidden {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(EhColor.textTertiary)
                }
                if tag.tagWeight != 0 {
                    // 权重条：数字本身不直观，一条相对长度能让「这个比那个更重」
                    // 在一列里横向可比
                    HStack(spacing: 6) {
                        ZStack(alignment: tag.tagWeight > 0 ? .leading : .trailing) {
                            Capsule().fill(EhColor.controlHighlight)
                            Capsule()
                                .fill(tag.tagWeight > 0 ? EhColor.success : EhColor.danger)
                                .frame(width: 40 * min(1, abs(Double(tag.tagWeight)) / 10))
                        }
                        .frame(width: 40, height: 3)

                        Text(tag.tagWeight > 0 ? "+\(tag.tagWeight)" : "\(tag.tagWeight)")
                            .font(EhFont.mono(12, weight: .medium))
                            .foregroundStyle(tag.tagWeight > 0 ? EhColor.success : EhColor.danger)
                            .frame(width: 30, alignment: .trailing)
                    }
                }
            }
        }
    }

    /// "female:glasses" → "female"
    private func namespace(of tag: String) -> String? {
        guard let idx = tag.firstIndex(of: ":"), idx != tag.startIndex else { return nil }
        return String(tag[tag.startIndex..<idx])
    }

    /// "female:glasses" → "glasses"
    private func bareName(of tag: String) -> String {
        guard let idx = tag.firstIndex(of: ":") else { return tag }
        return String(tag[tag.index(after: idx)...])
    }
}
