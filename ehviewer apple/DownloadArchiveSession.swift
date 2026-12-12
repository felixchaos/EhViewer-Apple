import Foundation
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A mounted Downloads workspace owns one archive request. Retiring it never
/// cancels the download, and a late result cannot present from an inactive view.
@MainActor @Observable
final class DownloadArchiveSession {
    enum Destination { case share, airDrop }

    private enum State {
        case idle
        case preparing(UUID)
        case presented(ExportedArchive)
        case failed(String)
    }

    private var state = State.idle
    @ObservationIgnored private var work: Task<Void, Never>?

    var isPreparing: Bool {
        if case .preparing = state { return true }
        return false
    }

    var presentation: ExportedArchive? {
        if case .presented(let archive) = state { return archive }
        return nil
    }

    var error: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    @discardableResult
    func start(_ destination: Destination,
               prepare: @escaping @MainActor () async throws -> ExportedArchive) -> Task<Void, Never>? {
        guard case .idle = state else { return nil }
        let id = UUID()
        state = .preparing(id)
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let archive = try await prepare()
                guard let self, owns(id), !Task.isCancelled else {
                    archive.discard()
                    return
                }
                work = nil
                #if os(macOS)
                // Finder and AirDrop receive a file they can use after this
                // workspace closes. Do not unlink a handed-off archive here.
                if destination == .airDrop {
                    guard let service = NSSharingService(named: .sendViaAirDrop),
                          service.canPerform(withItems: [archive.url]) else {
                        archive.discard()
                        state = .failed(String(localized: "隔空投送不可用。可改用 ZIP 分享。"))
                        return
                    }
                    service.perform(withItems: [archive.url])
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([archive.url])
                }
                state = .idle
                #else
                // The system sheet lets the user select a destination, including AirDrop.
                state = .presented(archive)
                #endif
            } catch {
                guard let self, owns(id) else { return }
                work = nil
                state = error is CancellationError || Task.isCancelled ? .idle : .failed(error.localizedDescription)
            }
        }
        work = task
        return task
    }

    private func owns(_ id: UUID) -> Bool {
        if case .preparing(let active) = state { return active == id }
        return false
    }

    func finishPresentation(_ id: String) {
        if presentation?.id == id { state = .idle }
    }

    func clearError() {
        if case .failed = state { state = .idle }
    }

    func retire() {
        work?.cancel()
        work = nil
        state = .idle
    }
}

struct DownloadArchivePresentation: ViewModifier {
    let session: DownloadArchiveSession

    func body(content: Content) -> some View {
        #if os(iOS)
        let current = session.presentation
        let item = Binding<ExportedArchive?>(get: { session.presentation }, set: {
            if $0 == nil, let id = current?.id { session.finishPresentation(id) }
        })
        #endif
        let workspace = content
            .overlay {
                if session.isPreparing {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在打包…").font(.footnote).foregroundStyle(.secondary)
                        Button("取消打包") { session.retire() }
                            .accessibilityIdentifier("downloads-cancel-archive")
                    }
                    .padding(20)
                    .background(EhColor.windowBackground, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .ehWindowOverlay(isPresented: session.error != nil) {
                EhMessageDialog(title: "分享失败", message: session.error ?? "",
                                identifier: "downloads-share-error-dialog",
                                buttons: [EhDialogButton("好") { session.clearError() }],
                                onCancel: { session.clearError() })
            }
        #if os(iOS)
        return workspace.sheet(item: item) { archive in
            ShareSheet(items: [archive.url]) { completed in
                // Only the native completion can tell cancellation from a handoff.
                if !completed { archive.discard() }
                session.finishPresentation(archive.id)
            }
        }
        #else
        return workspace
        #endif
    }
}
