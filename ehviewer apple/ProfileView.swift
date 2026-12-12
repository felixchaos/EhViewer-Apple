//
//  ProfileView.swift
//  ehviewer apple
//
//  账号资料 + 图片配额 — 对齐 Android GetProfileScene / HomeScene 的配额面板
//
//  `getProfile` 以前只用来在登录后取一次头像和昵称，`getHomeDetail` / `resetLimit`
//  更是写好后从来没有任何界面调用过。图片配额是 E-Hentai 最常被关心的状态之一
//  （超了就 509，看不了图），值得有个能随时查看和重置的地方。
//

import SwiftUI
import EhModels
import EhAPI
import EhCookie
import EhSettings

struct ProfileView: View {
    private var profile: AccountProfileStore { .shared }
    @State private var quota: HomeDetail?
    @State private var isLoading = true
    @State private var isResetting = false
    @State private var errorMessage: String?
    @State private var resetResult: String?

    /// A preference screen (EhPreferenceList), as Android's account rows in settings: the
    /// account, its avatar rows, then the image quota.
    var body: some View {
        EhPreferenceList {
            accountSection
            quotaSection
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ehPreferenceInset(.horizontal)
                    .padding(.vertical, 16)
                    .ehPreferenceDivider()
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .ehPushedPageHeader("账号资料")
    }

    /// `PreferenceCategory`: a 14 medium title in `colorAccent`.
    private func category(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(EhColor.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ehPreferenceInset(.horizontal)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - 账号

    private var accountSection: some View {
        VStack(spacing: 0) {
            category("账号")
            HStack(spacing: 14) {
                LocalAccountAvatar(bytes: profile.avatar, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayTitle)
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.textPrimary)
                    if let memberID = profile.memberID {
                        Text("UID \(memberID)")
                            .font(.system(size: 14))
                            .foregroundStyle(EhColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if case .loading = profile.nameState { EhProgressView(size: 24) }
            }
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 12)
            if let memberID = profile.memberID {
                LocalAccountAvatarEditor(memberID: memberID)
                    .id(memberID)
                    .ehPreferenceDivider()
                if case .failed = profile.nameState {
                    EhPreference(title: "重试读取用户名") { Task { await profile.refreshName(force: true) } }
                        .ehPreferenceDivider()
                }
            }
        }
    }

    // MARK: - 图片配额

    @ViewBuilder
    private var quotaSection: some View {
        category("图片配额")
        if let quota, quota.totalLimit > 0 {
            let ratio = min(1, max(0, Double(quota.currentUsed) / Double(quota.totalLimit)))
            VStack(alignment: .leading, spacing: 8) {
                EhPreferenceText(title: "剩余 \(quota.totalLimit - quota.currentUsed) / 共 \(quota.totalLimit)",
                                 summary: "今日已用 \(quota.currentUsed)")
                // A horizontal ProgressBar in `colorAccent`.
                ProgressView(value: ratio)
                    .tint(ratio > 0.9 ? EhColor.danger : EhColor.accent)
                    .accessibilityLabel("配额用量")
            }
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 16)
            if quota.resetCost > 0 {
                EhPreference(title: "重置配额", summary: isResetting ? "请稍候" : "花费 \(quota.resetCost) GP 重置",
                             enabled: !isResetting) { Task { await reset() } }
                    .ehPreferenceDivider()
            }
            if let resetResult {
                EhPreference(title: resetResult)
                    .ehPreferenceDivider()
            }
        } else if isLoading {
            HStack(spacing: 16) {
                EhProgressView(size: 24)
                Text("读取配额…")
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textSecondary)
                Spacer(minLength: 0)
            }
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 16)
        } else {
            EhPreference(title: "读不到配额信息，检查网络后重试。")
        }
        Text("浏览图片消耗配额。配额耗尽时返回 509。配额每日恢复，也可消耗 GP 重置。")
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ehPreferenceInset(.horizontal)
            .padding(.vertical, 16)
            .ehPreferenceDivider()
    }

    // MARK: - 数据

    private func load() async {
        isLoading = true
        errorMessage = nil
        resetResult = nil

        profile.synchronize()
        let member = profile.memberID
        guard let member else {
            quota = nil
            isLoading = false
            return
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            await profile.refreshName()
            isLoading = false
            return
        }
        #endif
        async let name: Void = profile.refreshName()
        let result = try? await EhAPI.shared.getHomeDetail()
        await name
        guard profile.memberID == member, !Task.isCancelled else {
            isLoading = false
            return
        }
        quota = result
        if result == nil { errorMessage = "无法读取图片配额。" }
        isLoading = false
    }

    private func reset() async {
        isResetting = true
        defer { isResetting = false }
        do {
            let updated = try await EhAPI.shared.resetLimit()
            guard updated.totalLimit > 0 else {
                quota = nil
                errorMessage = "无法确认重置结果。请刷新配额后再操作。"
                return
            }
            quota = updated
            resetResult = "已重置，当前 \(updated.currentUsed) / \(updated.totalLimit)"
        } catch {
            errorMessage = EhError.localizedMessage(for: error)
        }
    }
}
