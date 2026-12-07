import Foundation
import Observation
import EhDownload

/// A mounted detail observes the same queue owner as the Downloads workspace.
@MainActor @Observable
final class GalleryDetailDownloadStatus {
    struct ObservationKey: Equatable {
        let gid: Int64
        let active: Bool
    }

    @ObservationIgnored private var observationID: UUID?
    private var snapshot: (gid: Int64, action: GalleryDetailDownloadAction)?

    func action(for gid: Int64) -> GalleryDetailDownloadAction? {
        snapshot?.gid == gid ? snapshot?.action : nil
    }

    func observe(
        _ key: ObservationKey,
        changes: () async -> AsyncStream<Void> = { await AppDownloadRuntime.manager.observeQueueChanges() },
        read: (Int64) async -> Int = { await AppDownloadRuntime.manager.getTaskState(gid: $0) }
    ) async {
        guard key.active, !Task.isCancelled else { return }
        let id = UUID()
        observationID = id
        for await _ in await changes() {
            guard !Task.isCancelled, observationID == id else { return }
            let action = GalleryDetailDownloadAction(state: await read(key.gid))
            guard !Task.isCancelled, observationID == id else { return }
            if self.action(for: key.gid) != action {
                snapshot = (key.gid, action)
            }
        }
    }
}
