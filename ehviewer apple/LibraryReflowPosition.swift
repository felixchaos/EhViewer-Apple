import SwiftUI

#if os(iOS)
/// Plain storage: row geometry never invalidates the SwiftUI page while it scrolls.
final class LibraryReflowPosition {
    struct Restoration {
        let id = UUID()
        let gid: Int64
        let anchor: UnitPoint
    }

    private struct GeometrySnapshot {
        let viewport: CGRect
        let frames: [Int64: CGRect]
    }

    private var framesByLayout: [Bool: [Int64: CGRect]] = [:]
    private var viewportByLayout: [Bool: CGRect] = [:]
    private var snapshotsBeforeResize: [Bool: GeometrySnapshot] = [:]
    private var lastResize: [Bool: TimeInterval] = [:]
    private var lastRestoredByLayout: [Bool: Restoration] = [:]
    private let resizeWindow: TimeInterval = 0.5

    func setViewport(_ frame: CGRect, wide: Bool, minimumWideWidth: CGFloat? = 600) {
        guard frame.height > 0, frame.width > 0 else { return }
        if let minimumWideWidth, (frame.width >= minimumWideWidth) != wide { return }
        if let old = viewportByLayout[wide], abs(frame.width - old.width) >= 1 {
            let now = ProcessInfo.processInfo.systemUptime
            if now - (lastResize[wide] ?? -.infinity) > resizeWindow {
                snapshotsBeforeResize[wide] = GeometrySnapshot(viewport: old,
                    frames: framesByLayout[wide, default: [:]])
            }
            lastResize[wide] = now
        }
        viewportByLayout[wide] = frame
    }

    func update(_ frame: CGRect?, for gid: Int64, wide: Bool) {
        framesByLayout[wide, default: [:]][gid] = frame
    }

    func clearFallback() {
        lastRestoredByLayout.removeAll()
        snapshotsBeforeResize.removeAll()
        lastResize.removeAll()
    }

    func restore(fromWide: Bool, orderedGids: [Int64]) -> Restoration? {
        // SwiftUI animates through intermediate widths before switching
        // between List and grid. Prefer geometry from before that animation.
        let now = ProcessInfo.processInfo.systemUptime
        let resizing = now - (lastResize[fromWide] ?? -.infinity) <= resizeWindow
        let snapshot = resizing ? snapshotsBeforeResize[fromWide] : nil
        let viewport = snapshot?.viewport ?? viewportByLayout[fromWide] ?? .zero
        let frames = snapshot?.frames ?? framesByLayout[fromWide, default: [:]]
        defer {
            snapshotsBeforeResize[fromWide] = nil
            lastResize[fromWide] = nil
        }
        let visible = orderedGids.compactMap { gid -> (Int64, CGRect)? in
            guard let rect = frames[gid], rect.intersection(viewport).height > 4 else { return nil }
            return (gid, rect)
        }
        let request: Restoration
        if let last = orderedGids.last, let tail = frames[last],
           tail.minY < viewport.maxY + tail.height, tail.maxY > viewport.minY,
           visible.first?.0 != orderedGids.first {
            // During rotation the outgoing viewport can shrink before the
            // layout switches. Keep its tail when it was within one row.
            request = Restoration(gid: last, anchor: .bottom)
        } else if let first = orderedGids.first, visible.first?.0 == first {
            request = Restoration(gid: first, anchor: .top)
        } else if let center = visible.min(by: {
            abs($0.1.midY - viewport.midY) < abs($1.1.midY - viewport.midY)
        })?.0 {
            request = Restoration(gid: center, anchor: .center)
        } else if let previous = lastRestoredByLayout[fromWide],
                  orderedGids.contains(previous.gid) {
            request = Restoration(gid: previous.gid, anchor: previous.anchor)
        } else {
            return nil
        }
        lastRestoredByLayout[!fromWide] = request
        return request
    }
}

struct LibraryReflowSample: ViewModifier {
    let gid: Int64
    let wide: Bool
    let position: LibraryReflowPosition

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            position.update(frame, for: gid, wide: wide)
        }
        .onDisappear { position.update(nil, for: gid, wide: wide) }
    }
}
#endif
