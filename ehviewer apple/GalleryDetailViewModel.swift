//
//  GalleryDetailViewModel.swift
//  ehviewer apple
//
//  Detail data flow: load, cache, favourite, rating, comments preview.
//

import SwiftUI
import EhModels
import EhAPI
import EhSettings
import EhDatabase

// MARK: - ViewModel

/// Gallery identity and the committed account/site generation travel together.
struct GalleryDetailScope: Equatable {
    let gid: Int64
    let token: String
    let session: CloudFavoriteContext
}

/// A draft is only valid for the exact detail lifetime that opened it.
struct GalleryRatingRoute: Identifiable {
    let id = UUID()
    let scope: GalleryDetailScope
    fileprivate let lifetime: UUID
    let average: Float
}

@MainActor @Observable
class GalleryDetailViewModel {
    private(set) var isLoading = false
    private var detailLoadID: UUID?
    private var loadedDetailScope: GalleryDetailScope?
    var errorMessage: String?
    var detail: GalleryDetail?
    private(set) var favoriteMutationInFlight = false
    private var detailLifetime = UUID()
    private var ratingRequestID: UUID?
    var ratingPending: Bool { ratingRequestID != nil }
    /// The reader's saved start page (0-based), read once per load rather than in `body`.
    var readingStartPage = 0
    /// Comment bodies converted from HTML once per load, not in `body`.
    var processedComments: [ProcessedComment] = []

    struct ProcessedComment: Identifiable {
        let id: Int64
        let user: String
        let time: Date
        let body: String
    }

    // 从 GalleryDetail 导出的便捷属性
    var tags: [GalleryTagGroup] { detail?.tags ?? [] }
    var previewSet: PreviewSet? { detail?.previewSet }
    var previewPages: Int { detail?.previewPages ?? 0 }
    var comments: [GalleryComment] { detail?.comments.comments ?? [] }
    var hasMoreComments: Bool { detail?.comments.hasMore ?? false }
    var isRefreshing: Bool { isLoading && detail != nil }
    var canRefreshDetail: Bool { !isLoading && !ratingPending && !favoriteMutationInFlight }
    var hasGalleryCredentials: Bool { detail?.apiUid ?? -1 > 0 && !(detail?.apiKey.isEmpty ?? true) }

    /// 重置所有状态，准备加载新画廊 (修复 SwiftUI 视图复用导致显示旧数据的问题)
    func reset() {
        detailLoadID = nil
        loadedDetailScope = nil
        detailLifetime = UUID()
        ratingRequestID = nil
        isLoading = false
        errorMessage = nil
        detail = nil
        readingStartPage = 0
        processedComments = []
    }

    func activate(_ scope: GalleryDetailScope, fetchDetail: ((String) async throws -> GalleryDetail)? = nil) async {
        guard !Task.isCancelled, isCurrentSession(scope), loadedDetailScope != scope else { return }
        reset()
        await loadDetail(gid: scope.gid, token: scope.token, fetchDetail: fetchDetail)
    }

    private func isCurrentSession(_ scope: GalleryDetailScope) -> Bool {
        scope.session == GalleryActionService.shared.cloudFavoriteContext
    }

    func loadDetail(
        gid: Int64, token: String, forceReload: Bool = false,
        fetchDetail: ((String) async throws -> GalleryDetail)? = nil
    ) async {
        guard !isLoading, !forceReload || canRefreshDetail else { return }
        // GalleryDetailScene.prepareData: no gid to request → 找不到画廊.
        guard gid > 0, !token.isEmpty else {
            errorMessage = "找不到画廊"
            return
        }
        let requestID = UUID()
        detailLoadID = requestID
        isLoading = true
        errorMessage = nil
        defer {
            if detailLoadID == requestID {
                detailLoadID = nil
                isLoading = false
            }
        }

        let scope = GalleryDetailScope(gid: gid, token: token,
                                       session: GalleryActionService.shared.cloudFavoriteContext)
        func isCurrent() -> Bool {
            !Task.isCancelled && detailLoadID == requestID && isCurrentSession(scope)
        }

        do {
            let result: GalleryDetail
            let isCached: Bool
            if !forceReload, let cached = GalleryCache.shared.getDetail(gid: gid), cached.info.token == token {
                result = cached
                isCached = true
            } else {
                let url = GalleryActionService.shared.galleryURL(gid: gid, token: token)
                isCached = false
                if let fetchDetail {
                    result = try await fetchDetail(url)
                } else {
                    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                    if let fixture = try await EhOfflineUIFixture.galleryRefreshResponse(gid: gid, forceReload: forceReload) {
                        result = fixture
                    } else {
                        result = try await EhAPI.shared.getGalleryDetail(url: url, forceReload: forceReload)
                    }
                    #else
                    result = try await EhAPI.shared.getGalleryDetail(url: url, forceReload: forceReload)
                    #endif
                }
            }
            guard isCurrent() else { return }
            guard result.info.gid == gid, result.info.token == token else {
                throw EhError.parseError("Unexpected gallery identity")
            }

            if !isCached {
                GalleryCache.shared.putDetail(result)
                if !result.tags.isEmpty {
                    try? EhDatabase.shared.saveGalleryTags(gid: gid, groups: result.tags)
                }
            }

            var loadedDetail = isCached ? GalleryCache.shared.getDetail(gid: gid).flatMap {
                $0.info.token == token ? $0 : nil
            } ?? result : result
            // GalleryDetailParser skips comments by users in the comment blacklist.
            loadedDetail.comments = CommentBlacklist.visible(loadedDetail.comments)
            self.detail = loadedDetail
            loadedDetailScope = scope
            preprocessComments(self.detail?.comments.comments ?? result.comments.comments)
            checkReadingProgress(gid: gid)
            // Android records history when the detail loads (GalleryDetailScene
            // onGetGalleryDetailSuccess → EhDB.putHistoryInfo); its reader records none.
            let loaded = self.detail?.info ?? result.info
            Task { try? await ReadingHistoryStore.noteDetailLoaded(loaded) }
        } catch {
            guard isCurrent() else { return }
            // onGetGalleryDetailFailure: the readable error in the page tip (STATE_FAILED),
            // after a menu refresh too; a tap on the tip requests again.
            errorMessage = EhError.localizedMessage(for: error)
        }
    }

    func isFavorited(in scope: GalleryDetailScope, cache: GalleryStatusCache = .shared) -> Bool {
        let detailCloudFavorite = hasCurrentDetail(scope) && (detail?.isFavorited ?? false)
        return cache.isLocallyFavorited(gid: scope.gid)
            || cache.isCloudFavorited(gid: scope.gid, fallback: detailCloudFavorite)
    }

    func addFavorite(gid: Int64, token: String, slot: Int) async {
        guard !favoriteMutationInFlight else { return }
        favoriteMutationInFlight = true
        defer { favoriteMutationInFlight = false }
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        do {
            try await actions.addFavorite(gid: gid, token: token, slot: slot, context: context)
            guard actions.isCurrentCloudFavoriteContext(context) else { return }
            Haptics.success()
        } catch {
            // The shared service reports failure without changing the existing heart.
        }
    }

    func addLocalFavorite(gallery: GalleryInfo) {
        guard !favoriteMutationInFlight else { return }
        GalleryActionService.shared.addLocalFavorite(gallery: gallery)
    }

    func removeFavorite(gid: Int64, token: String) async {
        guard !favoriteMutationInFlight else { return }
        favoriteMutationInFlight = true
        defer { favoriteMutationInFlight = false }
        let actions = GalleryActionService.shared
        let context = actions.cloudFavoriteContext
        do {
            let location = try await actions.removeFavorite(gid: gid, token: token, context: context)
            if location == .cloud, !actions.isCurrentCloudFavoriteContext(context) { return }
            Haptics.impact()
        } catch {
            // The shared service reports failure without changing the existing heart.
        }
    }

    func updateComments(_ list: GalleryCommentList, scope: GalleryDetailScope) {
        let (gid, token) = (scope.gid, scope.token)
        guard isCurrentSession(scope), loadedDetailScope == scope,
              var current = detail, current.info.gid == gid, current.info.token == token else { return }
        current.comments = list
        detail = current
        if var cached = GalleryCache.shared.getDetail(gid: gid), cached.info.token == token {
            cached.comments = list
            GalleryCache.shared.putDetail(cached)
        }
        preprocessComments(list.comments)
    }

    func preprocessComments(_ rawComments: [GalleryComment]) {
        processedComments = rawComments.map { comment in
            ProcessedComment(id: comment.id, user: comment.user, time: comment.time,
                             body: GalleryCommentText.plain(comment.comment))
        }
    }

    /// Android re-reads the start page on resume (GalleryDetailScene.onResume).
    func checkReadingProgress(gid: Int64) {
        readingStartPage = ReaderProgressStore().savedPage(for: gid) ?? 0
    }

    func hasCurrentDetail(_ scope: GalleryDetailScope) -> Bool {
        loadedDetailScope == scope && isCurrentSession(scope)
    }

    func makeRatingRoute(for scope: GalleryDetailScope) -> GalleryRatingRoute? {
        guard hasCurrentDetail(scope), !isLoading, !ratingPending, hasGalleryCredentials,
              let detail else { return nil }
        return .init(scope: scope, lifetime: detailLifetime, average: detail.info.rating)
    }

    func rateGallery(
        _ route: GalleryRatingRoute, rating: Float, request: (() async throws -> RateResult)? = nil
    ) async {
        let scope = route.scope
        let (gid, token) = (scope.gid, scope.token)
        guard !Task.isCancelled, !isLoading, !ratingPending, route.lifetime == detailLifetime,
              hasCurrentDetail(scope), let detail, hasGalleryCredentials,
              let site = EhSite(rawValue: scope.session.siteID),
              rating.isFinite, (0.5...5).contains(rating), (rating * 2).rounded() == rating * 2 else { return }
        let requestID = UUID()
        ratingRequestID = requestID
        defer {
            if ratingRequestID == requestID { ratingRequestID = nil }
        }
        func isCurrent() -> Bool {
            !Task.isCancelled && ratingRequestID == requestID &&
                route.lifetime == detailLifetime && hasCurrentDetail(scope)
        }

        do {
            let result: RateResult
            if let request {
                result = try await request()
            } else {
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let fixture = try await EhOfflineUIFixture.galleryRatingResponse(gid: gid, rating: rating) {
                    result = fixture
                } else {
                    result = try await EhAPI.shared.rateGallery(apiUid: detail.apiUid, apiKey: detail.apiKey,
                        gid: gid, token: token, rating: rating, site: site)
                }
                #else
                result = try await EhAPI.shared.rateGallery(apiUid: detail.apiUid, apiKey: detail.apiKey,
                    gid: gid, token: token, rating: rating, site: site)
                #endif
            }
            guard isCurrent(), var current = self.detail else { return }
            guard result.rating.isFinite, (0.5...5).contains(result.rating), result.ratingCount >= 0 else {
                throw EhError.parseError("Invalid gallery rating result")
            }
            current.info.rating = result.rating
            current.ratingCount = result.ratingCount
            if var cached = GalleryCache.shared.getDetail(gid: gid) {
                if cached.info.token == token {
                    cached.info.rating = result.rating
                    cached.ratingCount = result.ratingCount
                    GalleryCache.shared.putDetail(cached)
                }
            } else {
                GalleryCache.shared.putDetail(current)
            }
            self.detail = current
            EhToast.success("评分成功")
        } catch {
            guard isCurrent() else { return }
            EhToast.failure("评分失败")
        }
    }


}
