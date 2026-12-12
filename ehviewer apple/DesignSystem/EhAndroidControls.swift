//
//  EhAndroidControls.swift
//  ehviewer apple
//
//  Android's controls: AppCompat's switch, check box, seek bar and spinner, and EhViewer's own
//  `com.hippo.widget.Slider`, shared by every screen that ports one. The radio button is
//  EhRadioMark (EhAlertDialog.swift).
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// AppCompat `SwitchCompat`: a 34×14 track and a 20 pt thumb that slides 20 pt.
/// On: `colorControlActivated` thumb over a 30 % track. Off: the theme's normal thumb
/// over a 30 % foreground track.
struct EhAndroidSwitch: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Capsule()
                .fill(isOn ? EhColor.accent.opacity(0.3) : EhColor.textPrimary.opacity(0.35))
                .frame(width: 34, height: 14)
            Circle()
                .fill(isOn ? EhColor.accent : EhColor.switchThumbNormal)
                .frame(width: 20, height: 20)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                .offset(x: isOn ? 10 : -10)
        }
        .frame(width: 40, height: 20)
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityHidden(true)
    }
}

/// AppCompat `CheckBox` (abc_btn_check_material): an 18 pt box with a 2 pt rim; checked
/// fills it with `colorControlActivated` and a white tick.
struct EhCheckBox: View {
    let checked: Bool

    var body: some View {
        ZStack {
            if checked {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(EhColor.accent)
                Path { path in
                    path.move(to: CGPoint(x: 3.5, y: 9.5))
                    path.addLine(to: CGPoint(x: 7, y: 13))
                    path.addLine(to: CGPoint(x: 14.5, y: 5.5))
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .square))
            } else {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(EhColor.textSecondary, lineWidth: 2)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

// MARK: - Seek bars

/// The two Android seek widgets the app ports, drawn by one control.
enum EhSeekStyle {
    /// AppCompat `SeekBar` (preference_widget_seekbar, dialog_gallery_menu, the reader's
    /// ReversibleSeekBar): a 2 pt track, the progress and a 12 pt thumb in the tint.
    case seekBar
    /// `com.hippo.widget.Slider` (dialog_go_to): a 2 pt track and a 12 pt thumb in
    /// `widgetColorThemeAccent`; while a finger is down the thumb turns into a 26×32 bubble
    /// that shows the value in 12 pt white.
    case slider
}

/// The colours of a seek bar, as roles resolved for the palette on screen.
struct EhSeekTint {
    var progress: EhRole
    var track: EhRole
    var thumb: EhRole
    /// The pressed thumb's halo (`colorControlHighlight`).
    var highlight: EhRole = EhColor.controlHighlight

    /// AppCompat on the app theme: `colorControlActivated` over the unselected drawable colour.
    static let seekBar = EhSeekTint(progress: EhColor.accent, track: EhColor.drawableSecondary, thumb: EhColor.accent)
    /// Style `Slider`: `widgetColorThemeAccent` over its `dark=false` track, 26 % black.
    static let slider = EhSeekTint(progress: EhColor.fabMini, track: EhRole(0x42000000), thumb: EhColor.fabMini)
    /// AppTheme.Gallery, a dark theme whatever the app's: teal over 30 % white.
    /// The track is `colorControlNormal` (70 % white) at the 30 % disabled alpha, 21 % white;
    /// the pressed halo samples 14 % white (shots android-reader 11, 12, 13).
    static let reader = EhSeekTint(progress: EhRole(0xFF009688), track: EhRole(0x36FFFFFF), thumb: EhRole(0xFF009688),
                                   highlight: EhRole(0x24FFFFFF))
}

/// An Android seek bar over whole steps. `value` follows the finger; `onEnd` reports the value a
/// release commits, or nil when the touch is cancelled (the value then returns to where it was).
/// An accessibility increment moves one step and commits it at once.
struct EhSeekBar: View {
    var style: EhSeekStyle = .seekBar
    let range: ClosedRange<Int>
    @Binding var value: Int
    var isEnabled = true
    /// ReversibleSeekBar: the bar is mirrored, its start on the right.
    var reversed = false
    /// Only the thumb takes a touch, so a drag that starts elsewhere on the bar scrolls the page.
    var thumbOnly = false
    var tint: EhSeekTint? = nil
    let accessibilityLabel: String
    var accessibilityValue: String? = nil
    var onBegin: () -> Void = {}
    var onEnd: (Int?) -> Void = { _ in }

    var body: some View {
        #if canImport(UIKit)
        EhSeekControlView(style: style, range: range, value: $value, isEnabled: isEnabled, reversed: reversed,
                          thumbOnly: thumbOnly, tint: tint ?? (style == .slider ? .slider : .seekBar),
                          label: accessibilityLabel, valueText: accessibilityValue ?? "\(value)",
                          onBegin: onBegin, onEnd: onEnd)
            .frame(height: style == .slider ? 48 : 32)
        #else
        Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(max(range.upperBound, range.lowerBound + 1)), step: 1) { editing in
            if editing { onBegin() } else { onEnd(value) }
        }
        .tint((tint ?? .seekBar).progress)
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue ?? "\(value)")
        #endif
    }
}

/// The go-to dialog's `com.hippo.widget.Slider`.
struct EhSlider: View {
    let range: ClosedRange<Int>
    @Binding var value: Int
    let accessibilityLabel: String
    var accessibilityValue: String? = nil

    var body: some View {
        EhSeekBar(style: .slider, range: range, value: $value, accessibilityLabel: accessibilityLabel,
                  accessibilityValue: accessibilityValue)
    }
}

#if canImport(UIKit)
private struct EhSeekControlView: UIViewRepresentable {
    let style: EhSeekStyle
    let range: ClosedRange<Int>
    @Binding var value: Int
    let isEnabled: Bool
    let reversed: Bool
    let thumbOnly: Bool
    let tint: EhSeekTint
    let label: String
    let valueText: String
    let onBegin: () -> Void
    let onEnd: (Int?) -> Void
    @Environment(\.ehPalette) private var palette

    func makeCoordinator() -> EhSeekControl.Coordinator {
        EhSeekControl.Coordinator(value: { value }, setValue: { value = $0 }, onBegin: onBegin, onEnd: onEnd)
    }

    func makeUIView(context: Context) -> EhSeekControl {
        let control = EhSeekControl(style: style)
        context.coordinator.attach(control)
        return control
    }

    func updateUIView(_ control: EhSeekControl, context: Context) {
        let coordinator = context.coordinator
        coordinator.value = { value }
        coordinator.setValue = { value = $0 }
        coordinator.onBegin = onBegin
        coordinator.onEnd = onEnd
        control.minimumValue = Float(range.lowerBound)
        control.maximumValue = Float(max(range.upperBound, range.lowerBound))
        control.reversed = reversed
        control.thumbOnly = thumbOnly
        control.isEnabled = isEnabled
        control.colors = (tint.progress.uiColor(palette), tint.track.uiColor(palette), tint.thumb.uiColor(palette))
        control.highlightColor = tint.highlight.uiColor(palette)
        if !control.isTracking {
            control.setValue(Float(min(max(value, range.lowerBound), range.upperBound)), animated: false)
        }
        control.accessibilityLabel = label
        control.accessibilityValue = valueText
        // The hosted control does not report its disabled state by itself.
        control.accessibilityTraits = isEnabled ? .adjustable : [.adjustable, .notEnabled]
    }
}

/// The UIKit control behind `EhSeekBar`: a UISlider, so VoiceOver and UI tests treat it as one,
/// with UIKit's drawing replaced by Android's. A touch anywhere on the bar moves the thumb
/// there (SeekBar.trackTouchEvent, Slider.onTouchEvent), not only a drag of the thumb; the
/// Slider animates that move as its progress animation does.
final class EhSeekControl: UISlider {
    let style: EhSeekStyle
    var reversed = false { didSet { if reversed != oldValue { setNeedsLayout() } } }
    var thumbOnly = false
    var colors: (progress: UIColor, track: UIColor, thumb: UIColor) = (.systemTeal, .systemGray, .systemTeal) {
        didSet { applyColors() }
    }
    var highlightColor: UIColor = .clear {
        didSet { halo.backgroundColor = highlightColor }
    }
    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            applyColors()
            setNeedsLayout()
        }
    }

    private let trackLayer = CALayer()
    private let progressLayer = CALayer()
    private let thumbView = UIView()
    /// SeekBar's pressed state: a 32 pt halo around a thumb grown from 12 to 18 pt.
    private let halo = UIView()
    private let bubble = UIView()
    private let bubbleShape = CAShapeLayer()
    private let bubbleLabel = UILabel()
    private var bubbleTimer: Timer?

    /// Slider: `thickness` 2, `radius` 6, BUBBLE_WIDTH × BUBBLE_HEIGHT 26 × 32.
    private static let thickness: CGFloat = 2
    private static let radius: CGFloat = 6
    private static let bubbleSize = CGSize(width: 26, height: 32)
    private static let haloRadius: CGFloat = 16
    private static let pressedThumbScale: CGFloat = 1.5
    /// A disabled SeekBar draws its thumb as a 7 pt ring in a gap of the track.
    private static let disabledRingRadius: CGFloat = 3.6
    private static let disabledGap: CGFloat = 6

    /// Where the track starts and ends: Slider keeps its thumb inside; SeekBar leaves room for it.
    private var inset: CGFloat { style == .slider ? Self.radius : 14 }

    init(style: EhSeekStyle) {
        self.style = style
        super.init(frame: .zero)
        // Draw nothing of UISlider's own.
        let clear = UIImage()
        setMinimumTrackImage(clear, for: .normal)
        setMaximumTrackImage(clear, for: .normal)
        setThumbImage(clear, for: .normal)
        setThumbImage(clear, for: .highlighted)
        clipsToBounds = false
        layer.addSublayer(trackLayer)
        layer.addSublayer(progressLayer)
        halo.isUserInteractionEnabled = false
        halo.bounds = CGRect(x: 0, y: 0, width: 2 * Self.haloRadius, height: 2 * Self.haloRadius)
        halo.layer.cornerRadius = Self.haloRadius
        halo.alpha = 0
        addSubview(halo)
        thumbView.isUserInteractionEnabled = false
        thumbView.layer.cornerRadius = Self.radius
        addSubview(thumbView)
        if style == .slider {
            bubble.isUserInteractionEnabled = false
            bubble.bounds = CGRect(origin: .zero, size: Self.bubbleSize)
            // BubbleView's pivot is its bottom centre.
            bubble.layer.anchorPoint = CGPoint(x: 0.5, y: 1)
            bubble.transform = CGAffineTransform(scaleX: 0.001, y: 0.001)
            bubbleShape.path = Self.bubblePath()
            bubble.layer.addSublayer(bubbleShape)
            bubbleLabel.font = .systemFont(ofSize: 12)
            bubbleLabel.textColor = .white
            bubbleLabel.textAlignment = .center
            // TEXT_CENTER: the text centres on the round part, 13 of 32 down.
            bubbleLabel.frame = CGRect(x: -10, y: 13 - 8, width: Self.bubbleSize.width + 20, height: 16)
            bubble.addSubview(bubbleLabel)
            addSubview(bubble)
        }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `pd_slider_bubble` in its 26 × 32 viewport.
    private static func bubblePath() -> CGPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 13, y: 0))
        path.addCurve(to: CGPoint(x: 26, y: 13.2), controlPoint1: CGPoint(x: 20.2, y: 0), controlPoint2: CGPoint(x: 26, y: 5.9))
        path.addCurve(to: CGPoint(x: 18.7, y: 26.1), controlPoint1: CGPoint(x: 26, y: 16.9), controlPoint2: CGPoint(x: 24, y: 20.8))
        path.addLine(to: CGPoint(x: 13, y: 32))
        path.addLine(to: CGPoint(x: 7.2, y: 26.2))
        path.addCurve(to: CGPoint(x: 0, y: 13.3), controlPoint1: CGPoint(x: 2, y: 20.8), controlPoint2: CGPoint(x: 0, y: 16.9))
        path.addCurve(to: CGPoint(x: 13, y: 0), controlPoint1: CGPoint(x: 0, y: 5.9), controlPoint2: CGPoint(x: 5.8, y: 0))
        path.close()
        return path.cgPath
    }

    private var showsDisabledRing: Bool { style == .seekBar && !isEnabled }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showsDisabledRing {
            // Disabled: no progress colour; the track dims and the thumb is a ring.
            let track = colors.track.withAlphaComponent(colors.track.cgColor.alpha * 0.4)
            trackLayer.backgroundColor = track.cgColor
            progressLayer.backgroundColor = track.cgColor
            thumbView.layer.borderColor = colors.track.withAlphaComponent(min(1, colors.track.cgColor.alpha * 1.45)).cgColor
        } else {
            trackLayer.backgroundColor = colors.track.cgColor
            progressLayer.backgroundColor = colors.progress.cgColor
        }
        bubbleShape.fillColor = colors.thumb.cgColor
        CATransaction.commit()
        thumbView.backgroundColor = showsDisabledRing ? .clear : colors.thumb
        thumbView.layer.borderWidth = showsDisabledRing ? 1.5 : 0
    }

    // MARK: Drawing

    private var fraction: CGFloat {
        let span = maximumValue - minimumValue
        guard span > 0 else { return 0 }
        return CGFloat((value - minimumValue) / span)
    }

    private func thumbX(_ fraction: CGFloat) -> CGFloat {
        let length = max(0, bounds.width - 2 * inset)
        return inset + length * (reversed ? 1 - fraction : fraction)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBar()
    }

    private func layoutBar() {
        let midY = bounds.midY
        let x = thumbX(fraction)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showsDisabledRing {
            // The two halves of the track stop short of the ring.
            let gap = Self.disabledGap
            progressLayer.frame = CGRect(x: inset, y: midY - Self.thickness / 2,
                                         width: max(0, x - gap - inset), height: Self.thickness)
            trackLayer.frame = CGRect(x: x + gap, y: midY - Self.thickness / 2,
                                      width: max(0, bounds.width - inset - x - gap), height: Self.thickness)
        } else {
            trackLayer.frame = CGRect(x: inset, y: midY - Self.thickness / 2,
                                      width: max(0, bounds.width - 2 * inset), height: Self.thickness)
            layoutProgress(x)
        }
        CATransaction.commit()
        let thumbRadius = showsDisabledRing ? Self.disabledRingRadius : Self.radius
        thumbView.bounds = CGRect(x: 0, y: 0, width: 2 * thumbRadius, height: 2 * thumbRadius)
        thumbView.layer.cornerRadius = thumbRadius
        thumbView.center = CGPoint(x: x, y: midY)
        halo.center = thumbView.center
        // The bubble's tip sits 2 above the thumb's top edge.
        bubble.center = CGPoint(x: x, y: midY - Self.radius - 2)
    }

    private func layoutProgress(_ x: CGFloat) {
        let start = reversed ? x : inset
        let end = reversed ? bounds.width - inset : x
        progressLayer.frame = CGRect(x: start, y: bounds.midY - Self.thickness / 2,
                                     width: max(0, end - start), height: Self.thickness)
    }

    override func setValue(_ value: Float, animated: Bool) {
        let old = fraction
        super.setValue(value, animated: false)
        bubbleLabel.text = String(Int(self.value.rounded()))
        guard animated, style == .slider, window != nil, bounds.width > 0 else {
            layoutBar()
            return
        }
        // startProgressAnimation: min(500, 50 ms × width px × the change), FAST_SLOW.
        let pixels = Double(bounds.width * traitCollection.displayScale)
        let duration = min(0.5, 0.05 * pixels * Double(abs(fraction - old)))
        let x = thumbX(fraction)
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.thumbView.center.x = x
            self.halo.center.x = x
            self.bubble.center.x = x
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layoutProgress(x)
        CATransaction.commit()
    }

    // MARK: Bubble

    private func setBubble(visible: Bool) {
        bubbleTimer?.invalidate()
        bubbleTimer = nil
        guard style == .slider else { return }
        let bubbleScale: CGFloat = visible ? 1 : 0.001
        // The thumb shrinks as the bubble grows (onDraw scales it by 1 - the bubble's scale).
        let thumbScale: CGFloat = visible ? 0.001 : 1
        UIView.animate(withDuration: 0.3, delay: 0,
                       options: [.beginFromCurrentState, visible ? .curveEaseOut : .curveEaseIn]) {
            self.bubble.transform = CGAffineTransform(scaleX: bubbleScale, y: bubbleScale)
            self.thumbView.transform = CGAffineTransform(scaleX: thumbScale, y: thumbScale)
        }
    }

    // MARK: Touch

    private func steppedValue(at point: CGPoint) -> Float {
        let length = max(1, bounds.width - 2 * inset)
        var f = (point.x - inset) / length
        if reversed { f = 1 - f }
        f = min(1, max(0, f))
        return (minimumValue + Float(f) * (maximumValue - minimumValue)).rounded()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let band = CGRect(x: 0, y: bounds.midY - max(22, bounds.height / 2), width: bounds.width,
                          height: max(44, bounds.height))
        guard thumbOnly else { return band.contains(point) }
        let x = thumbX(fraction)
        return band.intersection(CGRect(x: x - 14, y: band.minY, width: 28, height: band.height)).contains(point)
    }

    private func track(_ touch: UITouch) {
        let target = steppedValue(at: touch.location(in: self))
        guard target != value else { return }
        setValue(target, animated: true)
        sendActions(for: .valueChanged)
    }

    /// SeekBar (not Slider, whose thumb turns into the bubble): while pressed the thumb grows
    /// and a halo surrounds it (shot android-reader 12).
    private func setPressed(_ pressed: Bool) {
        guard style == .seekBar else { return }
        let scale: CGFloat = pressed ? Self.pressedThumbScale : 1
        UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.thumbView.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.halo.alpha = pressed ? 1 : 0
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        setPressed(true)
        track(touch)
        if style == .slider {
            // CheckForShowBubble: the bubble shows once the touch outlasts a tap.
            bubbleTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.setBubble(visible: true) }
            }
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        track(touch)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let touch { track(touch) }
        setBubble(visible: false)
        setPressed(false)
    }

    override func cancelTracking(with event: UIEvent?) {
        setBubble(visible: false)
        setPressed(false)
    }

    // MARK: Accessibility: one step per increment, whatever the range.

    override func accessibilityIncrement() { step(by: 1) }
    override func accessibilityDecrement() { step(by: -1) }

    private func step(by delta: Float) {
        guard isEnabled, !isTracking else { return }
        let target = min(maximumValue, max(minimumValue, value.rounded() + delta))
        guard target != value else { return }
        setValue(target, animated: false)
        sendActions(for: .valueChanged)
    }

    /// Turns the control's events into the bar's begin, value and end.
    @MainActor
    final class Coordinator: NSObject {
        var value: () -> Int
        var setValue: (Int) -> Void
        var onBegin: () -> Void
        var onEnd: (Int?) -> Void
        private(set) var tracking = false
        /// The value before the touch, restored by a cancel.
        private var origin = 0

        init(value: @escaping () -> Int, setValue: @escaping (Int) -> Void,
             onBegin: @escaping () -> Void, onEnd: @escaping (Int?) -> Void) {
            self.value = value
            self.setValue = setValue
            self.onBegin = onBegin
            self.onEnd = onEnd
        }

        func attach(_ control: UISlider) {
            control.addTarget(self, action: #selector(begin(_:)), for: .touchDown)
            control.addTarget(self, action: #selector(changed(_:)), for: .valueChanged)
            control.addTarget(self, action: #selector(finish(_:)), for: [.touchUpInside, .touchUpOutside])
            control.addTarget(self, action: #selector(cancel(_:)), for: .touchCancel)
        }

        @objc func begin(_ control: UISlider) {
            guard !tracking else { return }
            tracking = true
            origin = value()
            onBegin()
        }

        @objc func changed(_ control: UISlider) {
            let stepped = Int(control.value.rounded())
            if stepped != value() { setValue(stepped) }
            // An accessibility step has no touch: it commits at once.
            if !tracking { onEnd(stepped) }
        }

        @objc func finish(_ control: UISlider) {
            guard tracking else { return }
            tracking = false
            let stepped = Int(control.value.rounded())
            control.setValue(Float(stepped), animated: false)
            if stepped != value() { setValue(stepped) }
            onEnd(stepped)
        }

        @objc func cancel(_ control: UISlider) {
            guard tracking else { return }
            tracking = false
            control.setValue(Float(origin), animated: false)
            if origin != value() { setValue(origin) }
            onEnd(nil)
        }
    }
}
#endif

// MARK: - Spinner

/// AppCompat `Spinner`: the selected item's text and the dropdown triangle. A tap opens the
/// items in a ListPopupWindow at the spinner (EhPopupMenu anchored to it, above it where the
/// window has no room below), or with `dialogTitle` in a single-choice dialog.
struct EhSpinner<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    let identifier: String
    /// The row's title. Given, it labels the spinner and the selected item is its value;
    /// otherwise the selected item is the label.
    var label: String? = nil
    var font: Font = .system(size: 16)
    var color: EhRole = EhColor.textPrimary
    /// `spinnerMode="dialog"` with this `prompt`: the items open in a dialog, not a dropdown.
    var dialogTitle: String? = nil
    /// `spinnerMode="dialog"` without a prompt: an untitled dialog.
    var opensDialog = false
    /// `layout_width="match_parent"` (or a weight): the text keeps its 8dp start padding
    /// and the triangle sits at the end of the spinner's width.
    var fillsWidth = false
    var minHeight: CGFloat = 40
    @State private var isOpen = false
    @State private var anchor: CGRect = .zero
    // The dropdown is drawn in the window layer: it keeps the spinner's theme (the reader's
    // dialogs are dark whatever the app's theme is).
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ehAppearance) private var appearance

    private var selectedTitle: String {
        options.first { $0.value == selection }?.title ?? ""
    }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 8) {
                Text(selectedTitle)
                    .font(font)
                    .foregroundStyle(color)
                    .lineLimit(1)
                if fillsWidth { Spacer(minLength: 0) }
                // abc_spinner_mtrl_am_alpha: a small triangle at the end in `colorControlNormal`.
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(color.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(.leading, fillsWidth ? 8 : 0)
            .padding(.trailing, fillsWidth ? 18 : 0)
            .frame(minHeight: minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { anchor = $0 }
        .accessibilityLabel(label ?? selectedTitle)
        .accessibilityValue(label == nil ? "" : selectedTitle)
        .accessibilityIdentifier(identifier)
        .ehWindowOverlay(isPresented: isOpen) {
            Group {
                if dialogTitle != nil || opensDialog {
                    // spinnerMode="dialog": a single-choice AlertDialog titled with the prompt.
                    EhListDialog(title: dialogTitle, items: options.map(\.title),
                                 checked: options.firstIndex { $0.value == selection },
                                 identifier: "\(identifier)-dialog",
                                 onSelect: { index in
                                     isOpen = false
                                     selection = options[index].value
                                 },
                                 onCancel: { isOpen = false })
                } else {
                    EhPopupMenu(items: options.indices.map { index in
                        let option = options[index]
                        return EhPopupMenuItem(id: "\(identifier)-option-\(index)", title: option.title) {
                            isOpen = false
                            selection = option.value
                        }
                    }, identifier: "\(identifier)-popup", anchor: anchor, onDismiss: { isOpen = false })
                }
            }
            .environment(\.colorScheme, colorScheme)
            .environment(\.ehAppearance, appearance)
        }
    }
}
