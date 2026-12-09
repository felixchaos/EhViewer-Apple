import CoreGraphics
import Foundation

/// Snapshots the active reader recipient when a native user gesture starts.
/// Geometry reconfiguration can discard the gesture without submitting it.
struct ReaderArtworkZoomCapture {
    typealias Begin = () -> ((CGFloat) -> Void)?

    private struct Pending {
        let id: UUID
        let viewport: CGSize
        let initialMagnification: CGFloat
        let isNativePinch: Bool
        let apply: (CGFloat) -> Void
    }

    private var pending: Pending?

    @discardableResult
    mutating func begin(viewport: CGSize, magnification: CGFloat, source: Begin?, isNativePinch: Bool = false) -> UUID? {
        pending = nil
        guard viewport.width > 0, viewport.height > 0, let apply = source?() else { return nil }
        let id = UUID()
        pending = Pending(id: id, viewport: viewport, initialMagnification: magnification,
                          isNativePinch: isNativePinch, apply: apply)
        return id
    }

    mutating func cancel() { pending = nil }

    mutating func finish(id: UUID? = nil, viewport: CGSize, base: CGFloat, magnification: CGFloat,
                         nativePinchCancelled: Bool = false) -> (() -> Void)? {
        guard let pending, id == nil || pending.id == id else { return nil }
        self.pending = nil
        guard !(pending.isNativePinch && nativePinchCancelled),
              pending.viewport == viewport, magnification.isFinite,
              abs(pending.initialMagnification - magnification) > 0.001 else { return nil }
        let scale = base * magnification
        guard scale.isFinite && scale > 0 else { return nil }
        return { pending.apply(scale) }
    }
}
