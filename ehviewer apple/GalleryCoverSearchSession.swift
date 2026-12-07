import Foundation
import Observation
import EhAPI
import EhModels

/// One owner for a cover's result set, cursor chain, and outstanding request.
/// A retired owner is never reused, even after returning to the same account/site.
@MainActor @Observable
final class GalleryCoverSearchSession {
    enum Failure: Error { case missingCover }
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private(set) var phase = Phase.idle
    private(set) var galleries: [GalleryInfo] = []
    private(set) var nextURL: URL?
    private(set) var appending = false
    private(set) var appendFailed = false

    private var retired = false
    private var requestID: UUID?
    private var visitedPages: Set<URL> = []
    private var handledPageAttempt = 0

    func retire() {
        retired = true
        requestID = nil
        phase = .idle
        galleries = []
        nextURL = nil
        appending = false
        appendFailed = false
        visitedPages.removeAll()
    }

    func loadInitial(site: EhSite, isCurrent: () -> Bool, fetch: () async throws -> GalleryListResult) async {
        guard phase != .loaded, let id = begin(isCurrent: isCurrent) else { return }
        phase = .loading
        defer {
            if requestID == id {
                requestID = nil
                if phase == .loading { phase = .idle }
            }
        }
        do {
            let result = try await fetch()
            guard accepts(id: id, isCurrent: isCurrent) else { return }
            apply(result, site: site)
            phase = .loaded
        } catch Failure.missingCover {
            if accepts(id: id, isCurrent: isCurrent) { phase = .failed("封面缓存不可用") }
        } catch {
            if accepts(id: id, isCurrent: isCurrent) { phase = .failed("封面搜索失败") }
        }
    }

    func loadMore(attempt: Int, site: EhSite, isCurrent: () -> Bool,
                  fetch: (URL) async throws -> GalleryListResult) async {
        guard attempt != handledPageAttempt,
              let url = nextURL, !visitedPages.contains(url),
              let id = begin(isCurrent: isCurrent) else { return }
        handledPageAttempt = attempt
        appending = true
        appendFailed = false
        defer {
            if requestID == id {
                requestID = nil
                appending = false
            }
        }
        do {
            let result = try await fetch(url)
            guard accepts(id: id, isCurrent: isCurrent) else { return }
            visitedPages.insert(url)
            apply(result, site: site)
        } catch {
            if accepts(id: id, isCurrent: isCurrent) { appendFailed = true }
        }
    }

    private func begin(isCurrent: () -> Bool) -> UUID? {
        guard !retired, !Task.isCancelled, requestID == nil, isCurrent() else { return nil }
        let id = UUID()
        requestID = id
        return id
    }

    private func accepts(id: UUID, isCurrent: () -> Bool) -> Bool {
        !retired && !Task.isCancelled && requestID == id && isCurrent()
    }

    private func apply(_ result: GalleryListResult, site: EhSite) {
        var gids = Set(galleries.map(\.gid))
        let added = result.galleries.filter { $0.gid > 0 && gids.insert($0.gid).inserted }
        galleries.append(contentsOf: added)
        nextURL = added.isEmpty || result.nextPage == 0 ? nil : result.nextHref
            .flatMap { EhURL.imageSearchNavigationURL($0, site: site) }
            .flatMap { visitedPages.contains($0) ? nil : $0 }
    }
}
