import Foundation
import Observation
import EhDownload

/// A mounted detail observes queue state; the download manager still owns all
/// transfers and files. SwiftUI cancels the observation when the detail leaves.
@MainActor @Observable
final class GalleryDetailDownloadStatus {
    struct ObservationKey: Equatable {
        let gid: Int64
        let active: Bool
        fileprivate let revision: UInt
    }

    private var revision: UInt = 0
    private var snapshot: (gid: Int64, action: GalleryDetailDownloadAction)?

    func action(for gid: Int64) -> GalleryDetailDownloadAction? {
        snapshot?.gid == gid ? snapshot?.action : nil
    }

    func observationKey(for gid: Int64, active: Bool) -> ObservationKey {
        .init(gid: gid, active: active, revision: revision)
    }

    func invalidate() {
        revision &+= 1
    }

    func observe(
        _ key: ObservationKey,
        read: (Int64) async -> Int = { await AppDownloadRuntime.manager.getTaskState(gid: $0) },
        wait: () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }
    ) async {
        guard key.active else { return }
        while !Task.isCancelled, revision == key.revision {
            let action = GalleryDetailDownloadAction(state: await read(key.gid))
            guard !Task.isCancelled, revision == key.revision else { return }
            snapshot = (key.gid, action)
            guard action == .queued || action == .downloading else { return }
            do { try await wait() } catch { return }
        }
    }
}
