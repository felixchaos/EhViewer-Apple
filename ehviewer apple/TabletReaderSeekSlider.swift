#if os(iOS)
import SwiftUI
import UIKit

/// The thumb must pause the countdown on touch-down, including a hold or a
/// release that does not change the page. A value-only binding can't see that.
struct TabletReaderSeekSlider: UIViewRepresentable {
    let page: Int
    let maximum: Int
    let reversesTrack: Bool
    let onBegin: () -> Void
    let onPreview: (Int) -> Void
    let onFinish: (Int) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        makeControl(coordinator: context.coordinator)
    }

    func makeControl(coordinator: Coordinator) -> UISlider {
        let slider = PageStepSlider()
        slider.accessibilityIdentifier = "reader-seek-slider"
        slider.accessibilityLabel = String(localized: "阅读进度")
        slider.minimumTrackTintColor = UIColor(EhReaderChrome.accent)
        slider.addTarget(coordinator, action: #selector(Coordinator.begin(_:)), for: .touchDown)
        slider.addTarget(coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(coordinator, action: #selector(Coordinator.finish(_:)), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(coordinator, action: #selector(Coordinator.cancel(_:)), for: .touchCancel)
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        guard !context.coordinator.tracking else { return }
        // Direction follows the selected reading mode, not the app language.
        slider.semanticContentAttribute = reversesTrack ? .forceRightToLeft : .forceLeftToRight
        slider.maximumValue = Float(maximum)
        slider.setValue(Float(page), animated: false)
    }

    private final class PageStepSlider: UISlider {
        override func accessibilityIncrement() { adjustPage(by: 1) }
        override func accessibilityDecrement() { adjustPage(by: -1) }

        private func adjustPage(by step: Float) {
            // Semantic actions move through logical pages, regardless of visual direction.
            // Reuse valueChanged so an adjustment commits without a touch sequence.
            guard isEnabled, !isTracking else { return }
            let target = min(maximumValue, max(minimumValue, value.rounded() + step))
            guard value != target else { return }
            setValue(target, animated: false)
            sendActions(for: .valueChanged)
        }
    }

    final class Coordinator: NSObject {
        var parent: TabletReaderSeekSlider
        private(set) var tracking = false
        init(_ parent: TabletReaderSeekSlider) { self.parent = parent }

        @objc func begin(_ slider: UISlider) {
            tracking = true
            parent.onBegin()
        }

        @objc func changed(_ slider: UISlider) {
            if tracking {
                parent.onPreview(Int(slider.value.rounded()))
            } else {
                // Accessibility increments have no touch tracking sequence.
                parent.onFinish(Int(slider.value.rounded()))
            }
        }

        @objc func finish(_ slider: UISlider) {
            guard tracking else { return }
            tracking = false
            let page = Int(slider.value.rounded())
            slider.setValue(Float(page), animated: false)
            parent.onFinish(page)
        }

        @objc func cancel(_ slider: UISlider) {
            guard tracking else { return }
            tracking = false
            slider.setValue(Float(parent.page), animated: false)
            parent.onCancel()
        }
    }
}
#endif
