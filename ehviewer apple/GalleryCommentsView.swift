//
//  GalleryCommentsView.swift
//  ehviewer apple
//
//  Android GalleryCommentsScene (scene_gallery_comments.xml, docs/android-spec/detail.md C):
//  a Toolbar scene with the comment list, the reply FAB, the compose panel and the
//  item dialog.
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings
import EhDatabase
import EhParser

struct GalleryCommentsView: View {
    let gid: Int64
    let token: String
    let apiUid: Int64
    let apiKey: String

    let onChanged: (GalleryCommentList, CloudFavoriteContext) -> Void
    @State private var openedSession = GalleryActionService.shared.cloudFavoriteContext

    @State private var vm: GalleryCommentsViewModel
    @State private var loadRequest: UUID?

    /// The panel is shown while set. The draft outlives it: Back hides the panel and
    /// keeps the text (GalleryCommentsScene.onBackPressed); only a post clears it.
    @State private var composing: CommentComposeMode?
    @State private var draft = ""
    @State private var editRequest: GalleryComment?
    @FocusState private var inputFocused: Bool
    #if os(iOS)
    @Environment(\.ehWorkspaceBackRequest) private var backRequest
    @Environment(\.ehWorkspaceIsActive) private var workspaceIsActive
    @Environment(\.ehSceneNavigation) private var sceneNavigation
    #endif
    @State private var itemDialog: GalleryComment?
    @State private var voteStatus: CommentVoteStatus?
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
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) { fab }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if canComment, let mode = composing { editPanel(mode) }
            }
            .ehWindowOverlay(isPresented: itemDialog != nil) {
                if let itemDialog { itemDialogView(itemDialog) }
            }
            .ehWindowOverlay(isPresented: voteStatus != nil) {
                if let voteStatus { CommentVoteStatusDialog(status: voteStatus) { self.voteStatus = nil } }
            }
            .ehPushedPageHeader("画廊评论") {
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if sessionIsCurrent && EhOfflineUIFixture.detailSessionFixture {
                    Button("切换测试会话") { EhOfflineUIFixture.rotateDetailSession(gid: gid, token: token) }
                        .accessibilityIdentifier("gallery-comments-fixture-switch-session")
                }
                #endif
            }
            #if os(iOS)
            .ehHidesTabBar()
            // Back closes the panel first (GalleryCommentsScene.onBackPressed).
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
                        try await Task.sleep(for: .milliseconds(300))
                        try EhOfflineUIFixture.commentFailure(gid: gid)
                        return CommentBlacklist.visible(EhOfflineUIFixture.allFixtureComments)
                    }
                    #endif
                    return CommentBlacklist.visible(try await EhAPI.shared.getAllComments(gid: gid, token: token))
                }
                // RefreshCommentListener.onFailure: the progress row turns back into the
                // 点击加载更多评论 row, without a message.
                if sessionIsCurrent, let updated { onChanged(updated, openedSession) }
            }
            .task(id: voteRequest) { await vote() }
            .task(id: editRequest?.id) { await loadEditableText() }
            .onChange(of: sessionIsCurrent) { _, current in
                guard !current else { return }
                cancelLoading()
                voteRequest = nil
                composing = nil
                itemDialog = nil
            }
            .onDisappear {
                cancelLoading()
                voteRequest = nil
            }
    }

    // MARK: - List (C.2, C.3)

    @ViewBuilder
    private var content: some View {
        if !sessionIsCurrent {
            Text("账号或站点已更改。返回后重新打开评论。")
                .foregroundStyle(EhColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding()
                .accessibilityIdentifier("gallery-comments-session-ended")
                .ehTopAlignedPage()
        } else if vm.comments.isEmpty {
            // `tip`: big_sad_pandroid over 暂时没有评论.
            EhTip(text: "暂时没有评论", identifier: "gallery-comments-tip")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(vm.comments, id: \.id) { comment in
                        commentRow(comment)
                        // 1dp `dividerColor`, no inset, the last one shown too.
                        EhColor.divider.frame(height: 1)
                    }
                    if vm.hasMore { moreRow }
                }
                // `gallery_padding_bottom_fab`: the last row clears the FAB.
                .padding(.bottom, 80)
            }
        }
    }

    @ViewBuilder
    private var moreRow: some View {
        if vm.isLoading {
            // item_gallery_comment_progress
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(16)
        } else {
            // item_gallery_comment_more
            Button { loadRequest = UUID() } label: {
                Text("点击加载更多评论")
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(voteRequest != nil)
            .accessibilityIdentifier("gallery-comments-load-all")
        }
    }

    /// GalleryCommentsScene.onItemClick: a tap on a link opens it, anywhere else the item
    /// dialog. The row is a tap target, not a Button, so the text's links take their taps.
    private func commentRow(_ comment: GalleryComment) -> some View {
        GalleryCommentRow(user: comment.user, time: comment.time) {
            commentText(comment)
                .tint(EhColor.accent)
                .environment(\.openURL, OpenURLAction { openCommentLink($0) })
        }
        .contentShape(Rectangle())
        .onTapGesture { itemDialog = comment }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { itemDialog = comment }
        .accessibilityIdentifier("gallery-comment-row-\(comment.id)")
    }

    /// UrlOpener.openUrl(url, true) through EhUrlOpener.parseUrl: a gallery list link opens a
    /// gallery list scene with its ListUrlBuilder, a gallery link its detail in the app, an image
    /// page link the ProgressScene that finds its gallery and opens that detail; anything else
    /// the browser.
    private func openCommentLink(_ url: URL) -> OpenURLAction.Result {
        #if os(iOS)
        if let sceneNavigation, let builder = GalleryListUrlParser.parse(url.absoluteString) {
            let search = Self.listSearch(builder)
            let title = GalleryListSceneTitle.title(keyword: search.query, filters: search.initialFilters,
                                                    isWhatsHot: false)
            sceneNavigation.open(EhScenePage(kind: "list") { AnyView(GalleryListView(detailSearch: search, title: title)) })
            return .handled
        }
        if let sceneNavigation, let link = GallerySearchLink(url.absoluteString) {
            switch link {
            case .detail(let gid, let token):
                sceneNavigation.openGallery(WorkspaceGalleryDestination(gallery: GalleryInfo(gid: gid, token: token)))
            case .page:
                sceneNavigation.open(EhScenePage(kind: "list") {
                    AnyView(GallerySearchLinkPage(link: link, destination: { WorkspaceGalleryDestination(gallery: $0) }))
                })
            }
            return .handled
        }
        #endif
        return .systemAction
    }

    /// GalleryListScene's ACTION_LIST_URL_BUILDER: the list request a parsed list URL describes.
    static func listSearch(_ builder: ListUrlBuilder) -> GalleryBrowseSearch {
        let searchMode: SearchMode = switch builder.mode {
        case .uploader: .uploader
        case .tag: .tag
        default: .normal
        }
        return GalleryBrowseSearch(query: builder.keyword ?? "", applying: .init(
            mode: builder.mode, cacheMode: searchMode.rawValue, category: builder.category,
            advanceSearch: builder.advanceSearch, minRating: builder.minRating,
            pageFrom: builder.pageFrom, pageTo: builder.pageTo))
    }

    /// The body, then the score (`  +N`) and the edit time, both bold, 0.8x, secondary.
    private func commentText(_ comment: GalleryComment) -> Text {
        var text = Text(GalleryCommentText.attributed(comment.comment))
        let suffixFont = Font.system(size: 14 * 0.8, weight: .bold)
        if comment.id != 0 && comment.score != 0 {
            let score = comment.score > 0 ? "+\(comment.score)" : "\(comment.score)"
            text = text + Text(verbatim: "  \(score)").font(suffixFont).foregroundStyle(EhColor.textSecondary)
        }
        if let edited = comment.lastEdited {
            text = text + Text(verbatim: "\n\n上次修改时间：\(GalleryCommentText.timeAgo(edited))")
                .font(suffixFont).foregroundStyle(EhColor.textSecondary)
        }
        return text
    }

    // MARK: - Item dialog (C.4)

    /// GalleryCommentsScene.showCommentDialog: an untitled AlertDialog.setItems list.
    private func itemDialogView(_ comment: GalleryComment) -> some View {
        var items: [(title: String, action: () -> Void)] = [
            ("复制评论文字", {
                // ClipData.newPlainText(null, comment.comment): the comment as stored, its HTML.
                GalleryActionService.shared.copyGalleryText(comment.comment)
                EhToast.success("已复制到剪切板")
            }),
            ("加入黑名单", { blacklist(comment) }),
        ]
        if canComment && comment.editable {
            items.append(("修改评论", { editRequest = comment }))
        }
        let canVote = canComment && voteRequest == nil && !vm.isLoading
        if canVote && comment.voteUpAble {
            items.append((comment.voteUpEd ? "不再深表赞同" : "深表赞同", {
                voteRequest = CommentVoteRequest(id: comment.id, direction: 1)
            }))
        }
        if canVote && comment.voteDownAble {
            items.append((comment.voteDownEd ? "不是垃圾评论" : "垃圾评论", {
                voteRequest = CommentVoteRequest(id: comment.id, direction: -1)
            }))
        }
        if let state = comment.voteState, !state.isEmpty {
            items.append(("查看投票情况", { voteStatus = CommentVoteStatus(state) }))
        }
        return EhListDialog(title: nil, items: items.map(\.title), identifier: "gallery-comment-dialog",
                            onSelect: { index in
                                itemDialog = nil
                                items[index].action()
                            },
                            onCancel: { itemDialog = nil })
    }

    /// Android stores the commenter in its BlackList table and drops the row at once
    /// (EhDB.insertBlackList, mCommentList.DeleteComment). The user's other comments go the
    /// next time the list is parsed.
    private func blacklist(_ comment: GalleryComment) {
        do {
            try CommentBlacklist.block(comment)
        } catch {
            EhToast.failure("加入黑名单失败")
            debugLog("[Comments] 加入黑名单失败: \(error)")
            return
        }
        let list = vm.removeComment(id: comment.id)
        onChanged(list, openedSession)
    }

    private func vote() async {
        guard canComment, let request = voteRequest else { return }
        defer { if voteRequest == request { voteRequest = nil } }
        let prior = vm.comments.first(where: { $0.id == request.id })
        let wasSet = request.direction > 0 ? prior?.voteUpEd == true : prior?.voteDownEd == true
        do {
            let updated = try await vm.voteComment(commentId: request.id) {
                try requireCommentAccount()
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if EhOfflineUIFixture.commentsRefreshFixture(gid: gid) {
                    return VoteCommentResult(score: wasSet ? 0 : 4, vote: wasSet ? 0 : request.direction)
                }
                #endif
                return try await EhAPI.shared.voteComment(
                    apiUid: apiUid, apiKey: apiKey, gid: gid, token: token,
                    commentId: request.id, commentVote: request.direction
                )
            }
            if sessionIsCurrent, let updated {
                onChanged(updated, openedSession)
                EhToast.success(request.direction > 0
                    ? (wasSet ? "已不再深表赞同" : "已深表赞同")
                    : (wasSet ? "已不再钦定为垃圾评论" : "已钦定为垃圾评论"))
            }
        } catch {
            if sessionIsCurrent, !Task.isCancelled { EhToast.failure("投票失败") }
        }
    }

    private func cancelLoading() {
        loadRequest = nil
        vm.cancelLoading()
    }

    // MARK: - Compose (C.5)

    @ViewBuilder
    private var fab: some View {
        if canComment && composing == nil {
            Button {
                // prepareNewComment: back to a new comment; the text stays.
                composing = .new
            } label: {
                EhDrawableIcon("v_reply_dark_x24")
                    .foregroundStyle(EhColor.fabIcon)
                    .frame(width: 56, height: 56)
                    .background(EhColor.fabMain, in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel("发表评论")
            .accessibilityIdentifier("gallery-comments-compose")
        }
    }

    /// `edit_panel`: a 4dp top shadow over a `contentColorThemePrimary` bar holding the
    /// field (56-112dp, white cursor) and the send / pencil button.
    private func editPanel(_ mode: CommentComposeMode) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .top, endPoint: .bottom)
                .frame(height: 4)
                .accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: 0) {
                TextEditor(text: $draft)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.onPrimary)
                    .tint(EhColor.onPrimary)
                    .frame(minHeight: 56 - 22, maxHeight: 112 - 22)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .focused($inputFocused)
                    .accessibilityIdentifier("gallery-comment-input")
                Button(action: send) {
                    EhDrawableIcon(mode.isEditing ? "v_pencil_dark_x24" : "v_send_dark_x24")
                        .foregroundStyle(EhColor.onPrimary)
                        .frame(width: 56, height: 56)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.isEditing ? "修改评论" : "发送")
                .accessibilityIdentifier("gallery-comment-submit")
            }
            .background(EhColor.contentThemePrimary)
        }
        .onAppear { inputFocused = true }
    }

    /// Android posts and hides the panel at once; the text is cleared only on success.
    private func send() {
        guard let mode = composing else { return }
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        inputFocused = false
        composing = nil
        let editing = mode.editID
        Task {
            do {
                try requireCommentAccount()
                let list: GalleryCommentList
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if EhOfflineUIFixture.commentsFixture(gid: gid) {
                    list = GalleryCommentList(comments: [
                        GalleryComment(id: 501, editable: true, user: "Fixture reader", comment: text)
                    ])
                } else {
                    list = try await EhAPI.shared.commentGallery(
                        url: galleryUrl, comment: text, editId: editing.map { String($0) })
                }
                #else
                list = try await EhAPI.shared.commentGallery(
                    url: galleryUrl, comment: text, editId: editing.map { String($0) })
                #endif
                guard sessionIsCurrent else { return }
                let visible = CommentBlacklist.visible(list)
                cancelLoading()
                vm.replaceComments(visible)
                onChanged(visible, openedSession)
                draft = ""
                EhToast.success(editing == nil ? "评论成功" : "评论已被修改")
            } catch is CancellationError {
            } catch {
                guard sessionIsCurrent else { return }
                EhToast.failure((editing == nil ? "评论失败" : "修改评论失败") + "\n" + EhError.localizedMessage(for: error))
            }
        }
    }

    /// 修改评论: fetch the editable BBCode, then open the panel in edit mode with it.
    private func loadEditableText() async {
        guard let comment = editRequest else { return }
        defer { if editRequest?.id == comment.id { editRequest = nil } }
        do {
            try requireCommentAccount()
            let original: String
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.commentsFixture(gid: gid) {
                try EhOfflineUIFixture.commentFailure(gid: gid)
                original = "[b]Fixture original[/b]"
            } else {
                original = try await EhAPI.shared.getEditComment(
                    apiUid: apiUid, apiKey: apiKey, gid: gid, token: token, commentId: comment.id).comment
            }
            #else
            original = try await EhAPI.shared.getEditComment(
                apiUid: apiUid, apiKey: apiKey, gid: gid, token: token, commentId: comment.id).comment
            #endif
            guard !Task.isCancelled, canComment else { return }
            draft = original
            composing = .edit(comment.id)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            // GetEditCommentListener.onFailure.
            EhToast.failure("修改评论失败\n" + EhError.localizedMessage(for: error))
        }
    }
}

enum CommentComposeMode: Equatable {
    case new
    case edit(Int64)

    var isEditing: Bool { editID != nil }
    var editID: Int64? {
        if case .edit(let id) = self { return id }
        return nil
    }
}

// MARK: - Vote status (C.7)

/// The server's "user +1, user -1" list, split at each comma and at the last space.
struct CommentVoteStatus: Identifiable {
    let id = UUID()
    let rows: [(user: String, vote: String)]

    init(_ state: String) {
        rows = state.split(separator: ",").map { part in
            let text = part.trimmingCharacters(in: .whitespaces)
            guard let space = text.lastIndex(of: " ") else { return (text, "") }
            return (String(text[..<space]), String(text[text.index(after: space)...]))
        }
    }
}

/// The vote list: an untitled AlertDialog with one 48dp row per voter, the vote at the end.
private struct CommentVoteStatusDialog: View {
    let status: CommentVoteStatus
    let onCancel: () -> Void

    var body: some View {
        EhAlertDialog(identifier: "gallery-comment-vote-status", onCancel: onCancel) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(status.rows.indices, id: \.self) { index in
                        if index > 0 {
                            EhColor.divider.frame(height: 1).padding(.horizontal, EhDialogMetrics.padding)
                        }
                        HStack {
                            Text(verbatim: status.rows[index].user)
                                .foregroundStyle(EhColor.textPrimary)
                            Spacer(minLength: 8)
                            Text(verbatim: status.rows[index].vote)
                                .foregroundStyle(EhColor.textSecondary)
                        }
                        .font(.system(size: EhDialogMetrics.messageSize))
                        .lineLimit(1)
                        .padding(.horizontal, EhDialogMetrics.padding)
                        .frame(minHeight: EhDialogMetrics.rowHeight)
                    }
                }
                .padding(.top, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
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

    func removeComment(id: Int64) -> GalleryCommentList {
        listRevision = UUID()
        comments.removeAll { $0.id == id }
        return GalleryCommentList(comments: comments, hasMore: hasMore)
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
