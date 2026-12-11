//
//  GalleryCommentsView.swift
//  ehviewer apple
//
//  评论列表页面 (对齐 Android GalleryCommentsScene)
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings
import EhDatabase

struct GalleryCommentsView: View {
    let gid: Int64
    let token: String
    let apiUid: Int64
    let apiKey: String
    
    let onChanged: (GalleryCommentList, CloudFavoriteContext) -> Void
    @State private var openedSession = GalleryActionService.shared.cloudFavoriteContext

    @State private var vm: GalleryCommentsViewModel
    @State private var loadRequest: UUID?

    @State private var composing: CommentComposeTarget?
    #if os(iOS)
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    #endif
    @State private var actionCommentID: Int64?
    @State private var voteRequest: CommentVoteRequest?

    private struct CommentVoteRequest: Equatable {
        let id: Int64
        let direction: Int
    }

    init(gid: Int64, token: String, apiUid: Int64, apiKey: String,
         initialComments: [GalleryComment], hasMore: Bool,
         onChanged: @escaping (GalleryCommentList, CloudFavoriteContext) -> Void = { _, _ in }) {
        self.gid = gid
        self.token = token
        self.apiUid = apiUid
        self.apiKey = apiKey
        self.onChanged = onChanged
        _vm = State(initialValue: GalleryCommentsViewModel(comments: initialComments, hasMore: hasMore))
    }

    private var sessionIsCurrent: Bool {
        openedSession == GalleryActionService.shared.cloudFavoriteContext
    }

    private func requireCurrentSession() throws {
        guard !Task.isCancelled, sessionIsCurrent else { throw CancellationError() }
    }

    private var canComment: Bool {
        sessionIsCurrent && AccountProfileStore.shared.isSignedIn
    }

    private func requireCommentAccount() throws {
        guard !Task.isCancelled, canComment else { throw CancellationError() }
    }

    private var galleryUrl: String {
        "\(GalleryActionService.siteBaseURL)g/\(gid)/\(token)/"
    }
    
    var body: some View {
        ScrollView {
            if !sessionIsCurrent {
                Text("账号或站点已更改。返回后重新打开评论。")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .accessibilityIdentifier("gallery-comments-session-ended")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if vm.comments.isEmpty && !vm.hasMore {
                        Text("暂无评论")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                    ForEach(Array(vm.comments.enumerated()), id: \.offset) { idx, comment in
                        commentRow(comment)
                    
                        if idx < vm.comments.count - 1 {
                            Divider()
                                .padding(.leading)
                        }
                    }
                
                    if vm.hasMore {
                        VStack(spacing: 8) {
                            if vm.isLoading {
                                ProgressView("正在加载评论")
                                Button("取消") { cancelLoading() }
                                    .accessibilityIdentifier("gallery-comments-cancel-loading")
                            } else {
                                if vm.loadFailed { Text("评论加载失败。") }
                                Button(vm.loadFailed ? "重试" : "加载全部评论") {
                                    loadRequest = UUID()
                                }
                                .disabled(voteRequest != nil)
                                .accessibilityIdentifier("gallery-comments-load-all")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                    }
                }
            }
        }
        .ehPushedPageHeader("评论 (\(vm.comments.count)\(vm.hasMore ? "+" : ""))") {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if sessionIsCurrent && EhOfflineUIFixture.detailSessionFixture {
                Button("切换测试会话") { EhOfflineUIFixture.rotateDetailSession(gid: gid, token: token) }
                    .accessibilityIdentifier("gallery-comments-fixture-switch-session")
            }
            #endif
            if canComment && composing == nil {
                Button {
                    composing = CommentComposeTarget(comment: nil)
                } label: {
                    Label("发表评论", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier("gallery-comments-compose")
            }
        }
        #if os(iOS)
        .ehHidesTabBar()
        // Back closes the composer first (Android GalleryCommentsScene.onBackPressed).
        .ehWorkspaceLocalBack(composing != nil)
        .onChange(of: backRequest) { _, _ in
            guard workspaceIsActive else { return }
            composing = nil
        }
        #endif
        .task(id: loadRequest) {
            guard sessionIsCurrent, loadRequest != nil else { return }
            let updated = await vm.loadAllComments {
                try requireCurrentSession()
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if EhOfflineUIFixture.commentsRefreshFixture(gid: gid) {
                    return EhOfflineUIFixture.allFixtureComments
                }
                #endif
                return try await EhAPI.shared.getAllComments(gid: gid, token: token)
            }
            if sessionIsCurrent, let updated { onChanged(updated, openedSession) }
        }
        .task(id: voteRequest) {
            guard canComment, let request = voteRequest else { return }
            defer { if voteRequest == request { voteRequest = nil } }
            do {
                let updated = try await vm.voteComment(commentId: request.id) {
                    try requireCommentAccount()
                    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                    if EhOfflineUIFixture.commentsRefreshFixture(gid: gid) {
                        let prior = vm.comments.first(where: { $0.id == request.id })
                        let alreadySet = request.direction > 0 ? prior?.voteUpEd == true : prior?.voteDownEd == true
                        return VoteCommentResult(score: alreadySet ? 0 : 4, vote: alreadySet ? 0 : request.direction)
                    }
                    #endif
                    return try await EhAPI.shared.voteComment(
                        apiUid: apiUid, apiKey: apiKey, gid: gid, token: token,
                        commentId: request.id, commentVote: request.direction
                    )
                }
                if sessionIsCurrent, let updated { onChanged(updated, openedSession) }
            } catch {
                if sessionIsCurrent, !Task.isCancelled { EhToast.failure("无法确认投票结果。") }
            }
        }
        .onChange(of: sessionIsCurrent) { _, current in
            guard !current else { return }
            cancelLoading()
            voteRequest = nil
            composing = nil
            actionCommentID = nil
        }
        .onDisappear {
            cancelLoading()
            voteRequest = nil
        }
        .navigationBarBackButtonHidden(composing != nil)
        .toolbar {
            // Outside the shell the stack's back button is hidden while composing.
            if composing != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        composing = nil
                    } label: {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .accessibilityIdentifier("gallery-comments-composer-back")
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if canComment, let target = composing {
                CommentComposerView(
                    isEditing: target.comment != nil,
                    loadOriginal: {
                        try requireCommentAccount()
                        guard let id = target.comment?.id else { return "" }
                        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                        if EhOfflineUIFixture.commentsFixture(gid: gid) { return "[b]Fixture original[/b]" }
                        #endif
                        return try await EhAPI.shared.getEditComment(
                            apiUid: apiUid, apiKey: apiKey, gid: gid, token: token, commentId: id
                        ).comment
                    },
                    post: { text in
                        try requireCommentAccount()
                        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                        if EhOfflineUIFixture.commentsFixture(gid: gid) {
                            return GalleryCommentList(comments: [
                                GalleryComment(id: 501, editable: true, user: "Fixture reader", comment: text)
                            ])
                        }
                        #endif
                        return try await EhAPI.shared.commentGallery(
                            url: galleryUrl, comment: text, editId: target.comment.map { String($0.id) }
                        )
                    },
                    onPosted: { list in
                        guard sessionIsCurrent else { return }
                        cancelLoading()
                        vm.replaceComments(list)
                        onChanged(list, openedSession)
                        composing = nil
                    }
                )
                .id(target.id)
            }
        }
    }

    private func cancelLoading() {
        loadRequest = nil
        vm.cancelLoading()
    }

    // MARK: - 单条评论
    
    private func commentRow(_ comment: GalleryComment) -> some View {
        Button {
            actionCommentID = comment.id
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                // 头部：用户名、上传者徽标、时间、分数
                HStack(spacing: 8) {
                    Text(comment.user)
                        .font(EhFont.body.weight(.semibold))
                        .foregroundStyle(EhColor.textPrimary)

                    // 上传者本人的评论单独标出来：同一串评论里，作者的说明
                    // （补图、修正、致歉）和读者的闲聊分量完全不同。
                    // 服务端不单独下发标记，但上传者评论的 id 固定为 0（也因此不可投票）。
                    if comment.id == 0 {
                        Text("上传者")
                            .font(EhFont.footnote.weight(.semibold))
                            .foregroundStyle(EhColor.onPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(EhColor.primary))
                    }

                    Spacer(minLength: 4)

                    Text(comment.time, style: .date)
                        .font(EhFont.mono(11))
                        .foregroundStyle(EhColor.textTertiary)

                    if comment.score != 0 {
                        Text(comment.score > 0 ? "+\(comment.score)" : "\(comment.score)")
                            .font(EhFont.mono(12, weight: .semibold))
                            .foregroundStyle(comment.score > 0 ? EhColor.success : EhColor.danger)
                    }
                }

                // 评论内容 (HTML 转纯文本，完整显示)
                Text(comment.comment.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                    .font(EhFont.body)
                    .foregroundStyle(EhColor.textPrimary)
            
                // 编辑信息
                if let lastEdited = comment.lastEdited {
                    Text("最后编辑: \(lastEdited, style: .date)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-comment-row-\(comment.id)")
        .confirmationDialog("评论操作", isPresented: Binding(
            get: { actionCommentID == comment.id },
            set: { if !$0 && actionCommentID == comment.id { actionCommentID = nil } }
        ), titleVisibility: .visible) {
            Button("复制评论内容") { copyComment(comment) }
            if canComment && comment.editable {
                Button("编辑") { composing = CommentComposeTarget(comment: comment) }
            }
            if canComment && comment.voteUpAble && voteRequest == nil && !vm.isLoading {
                Button(comment.voteUpEd ? "撤销赞同" : "赞同") {
                    voteRequest = CommentVoteRequest(id: comment.id, direction: 1)
                }
            }
            if canComment && comment.voteDownAble && voteRequest == nil && !vm.isLoading {
                Button(comment.voteDownEd ? "撤销反对" : "反对") {
                    voteRequest = CommentVoteRequest(id: comment.id, direction: -1)
                }
            }
        }
        .contextMenu {
            Button { copyComment(comment) } label: {
                Label("复制评论内容", systemImage: "doc.on.doc")
            }
            if !comment.user.isEmpty {
                Button(role: .destructive) {
                    blockCommenter(comment.user)
                } label: {
                    Label("屏蔽「\(comment.user)」", systemImage: "person.slash")
                }
            }
        }
    }

    private func copyComment(_ comment: GalleryComment) {
        #if os(iOS)
        UIPasteboard.general.string = Self.plainText(comment.comment)
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.plainText(comment.comment), forType: .string)
        #endif
        EhToast.success("已复制评论")
    }

    /// 复制时给纯文本，不给 HTML —— 评论正文在模型里是带标签的原始 HTML，
    /// 直接贴出去是一串 <br> 和 <a href>。
    private static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把评论者加进过滤器。
    /// mode 1 = 上传者过滤，与 FilterView 里那一类是同一套（评论者用的也是
    /// E-Hentai 的用户名，和上传者同一个命名空间）。
    private func blockCommenter(_ user: String) {
        do {
            try GalleryFilterStore.shared.apply(.add(mode: 1, text: user))
            EhToast.success("已屏蔽「\(user)」")
        } catch {
            EhToast.failure("屏蔽失败")
            debugLog("[Comments] 屏蔽评论者失败: \(error)")
        }
    }
}

// MARK: - ViewModel

@MainActor
@Observable
final class GalleryCommentsViewModel {
    private(set) var comments: [GalleryComment]
    private(set) var hasMore: Bool
    private(set) var isLoading = false
    private(set) var loadFailed = false
    private var activeLoad: UUID?
    private var listRevision = UUID()

    init(comments: [GalleryComment], hasMore: Bool) {
        self.comments = comments
        self.hasMore = hasMore
    }

    func replaceComments(_ list: GalleryCommentList) {
        listRevision = UUID()
        comments = list.comments
        hasMore = list.hasMore
        loadFailed = false
    }

    func cancelLoading() {
        activeLoad = nil
        isLoading = false
    }

    @discardableResult
    func loadAllComments(fetch: @MainActor () async throws -> GalleryCommentList) async -> GalleryCommentList? {
        guard hasMore, activeLoad == nil, !Task.isCancelled else { return nil }
        let id = UUID()
        activeLoad = id
        isLoading = true
        loadFailed = false
        defer {
            if activeLoad == id { cancelLoading() }
        }

        do {
            let result = try await fetch()
            guard activeLoad == id, !Task.isCancelled else { return nil }
            replaceComments(result)
            return result
        } catch {
            if activeLoad == id, !Task.isCancelled, !(error is CancellationError) { loadFailed = true }
            return nil
        }
    }

    func voteComment(
        commentId: Int64, send: @MainActor () async throws -> VoteCommentResult
    ) async throws -> GalleryCommentList? {
        let revision = listRevision
        let result = try await send()
        guard !Task.isCancelled, listRevision == revision,
              let index = comments.firstIndex(where: { $0.id == commentId }) else { return nil }
        comments[index].score = result.score
        comments[index].voteUpEd = result.vote > 0
        comments[index].voteDownEd = result.vote < 0
        return GalleryCommentList(comments: comments, hasMore: hasMore)
    }
}

#Preview {
    NavigationStack {
        GalleryCommentsView(
            gid: 12345,
            token: "abc123",
            apiUid: -1,
            apiKey: "",
            initialComments: [],
            hasMore: true
        )
    }
}
