import SwiftUI

#if os(iOS)
import UIKit

/// Moves only the reader presentation. Its owner stays mounted, so the
/// existing list/detail and scroll position are what the drag reveals.
struct ReaderInteractiveBack: ViewModifier {
    var enabled = true
    var installsBridge = true
    let onDismiss: () -> Void

    @State private var offset: CGFloat = 0
    @State private var finishing = false

    func body(content: Content) -> some View {
        content.offset(x: offset).allowsHitTesting(!finishing)
            .background {
                if installsBridge {
                    LeadingEdgeBackBridge(enabled: enabled && !finishing, onProgress: updateOffset, onFinish: finish)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(.container)
                        .allowsHitTesting(false)
                }
            }
    }

    private func updateOffset(_ distance: CGFloat) {
        guard !finishing else { return }
        withoutAnimation { offset = distance }
    }

    private func finish(_ commit: Bool, width: CGFloat) {
        guard !finishing else { return }
        guard width > 0 else {
            if commit {
                finishing = true
                onDismiss()
            }
            return
        }
        guard commit else {
            withAnimation(.easeOut(duration: 0.20)) { offset = 0 }
            return
        }

        finishing = true
        let remaining = max(0, width - offset)
        let duration = min(0.27, max(0.12, remaining / 1_850))
        withAnimation(.easeOut(duration: duration), completionCriteria: .removed) {
            offset = width
        } completion: {
            // Keep the reader offscreen; the cover's default vertical
            // dismissal must not pull it back into view after the drag.
            withoutAnimation { onDismiss() }
        }
    }

    private func withoutAnimation(_ changes: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, changes)
    }
}

#endif
