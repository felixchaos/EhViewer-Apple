//
//  EhPreference.swift
//  ehviewer apple
//
//  Android's preference rows (androidx PreferenceFragmentCompat with the
//  `com.hippo.preference.*` classes) as SwiftUI views: one list per settings
//  page, rows separated by thin dividers, no category headers
//  (docs/android-spec/settings.md §1.6). Sizes are Android dp, measured on the
//  emulator screenshots (shots/android/index.md): one-line rows 54, two-line
//  rows 73, text inset 16.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Page-local metrics of Android's preference screens.
enum EhPreferenceMetrics {
    /// `listPreferredItemPaddingLeft/Right`.
    static let inset: CGFloat = 16
    /// One-line row height (141 px at 2.625).
    static let oneLineHeight: CGFloat = 54
    static let verticalPadding: CGFloat = 16
    /// SwitchCompat (`preference_widget_fixed_switch`, padding 16): its thumb ends 36 from the edge.
    static let switchTrailing: CGFloat = 36
    /// The seek bar row lays its bar 32 in from both edges.
    static let seekBarInset: CGFloat = 32
    /// Settings headers list (`BasePreference`): 200 px rows, icon at 16, title at 72.
    static let headerRowHeight: CGFloat = 76
    static let headerTitleInset: CGFloat = 72
}

// MARK: - List

/// One preference screen: a plain scrolling column on the window background.
struct EhPreferenceList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .background(EhColor.windowBackground)
    }
}

/// androidx draws a divider between two rows when both allow it; on these pages that is
/// every pair except the ones the XML leaves bare (e.g. 系统主题 under the nav-bar switch).
struct EhPreferenceDivider: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // `?android:listDivider` is 2 px on the 420 dpi emulator.
        EhColor.divider
            .frame(height: 2 / max(displayScale, 1))
            .accessibilityHidden(true)
    }
}

private struct EhPreferenceDividerAbove: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if shown { EhPreferenceDivider() }
            content
        }
    }
}

extension View {
    /// The divider androidx draws above a row (`allowDividerAbove`).
    func ehPreferenceDivider(_ shown: Bool = true) -> some View {
        modifier(EhPreferenceDividerAbove(shown: shown))
    }
}

// MARK: - Row text

/// Title (16, `textColorPrimary`) over an optional summary (14, `textColorSecondary`).
struct EhPreferenceText: View {
    let title: String
    var summary: String?
    var summaryIdentifier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textSecondary)
                    .lineLimit(10)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(summaryIdentifier ?? "")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The frame every row shares: text inset 16, 16 above and below, at least one line high.
private struct EhPreferenceRowFrame: ViewModifier {
    var trailing: CGFloat = EhPreferenceMetrics.inset
    func body(content: Content) -> some View {
        content
            .padding(.leading, EhPreferenceMetrics.inset)
            .padding(.trailing, trailing)
            .padding(.vertical, EhPreferenceMetrics.verticalPadding)
            .frame(maxWidth: .infinity, minHeight: EhPreferenceMetrics.oneLineHeight, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// Android's list press state: `colorControlHighlight` over the row.
struct EhPreferenceRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? EhColor.controlHighlight : EhRole(0x00000000))
    }
}

// MARK: - Rows

/// A plain `Preference`: tapping runs `action`. Without an action it is read-only text
/// (version, 系统主题), whose title and summary stay separate accessibility texts.
struct EhPreference: View {
    let title: String
    var summary: String?
    var identifier: String?
    var summaryIdentifier: String?
    var enabled = true
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) {
                EhPreferenceText(title: title, summary: summary)
                    .modifier(EhPreferenceRowFrame())
            }
            .buttonStyle(EhPreferenceRowButtonStyle())
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.38)
            .accessibilityLabel(title)
            .accessibilityValue(summary ?? "")
            .accessibilityIdentifier(identifier ?? "")
        } else {
            EhPreferenceText(title: title, summary: summary, summaryIdentifier: summaryIdentifier)
                .modifier(EhPreferenceRowFrame())
                .opacity(enabled ? 1 : 0.38)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier ?? "")
        }
    }
}

/// `SwitchPreference`: the whole row toggles; the switch sits at the trailing edge.
/// `summaryOn` / `summaryOff` show per state when given.
struct EhSwitchPreference: View {
    let title: String
    var summary: String?
    var summaryOn: String?
    var summaryOff: String?
    @Binding var isOn: Bool
    var identifier: String?
    var enabled = true

    var body: some View {
        let shown = isOn ? (summaryOn ?? summary) : (summaryOff ?? summary)
        Button { isOn.toggle() } label: {
            HStack(spacing: 16) {
                EhPreferenceText(title: title, summary: shown)
                EhAndroidSwitch(isOn: isOn)
            }
            .modifier(EhPreferenceRowFrame(trailing: EhPreferenceMetrics.switchTrailing))
        }
        .buttonStyle(EhPreferenceRowButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        // One switch element for VoiceOver and UI tests, labelled by the title.
        .accessibilityRepresentation {
            Toggle(isOn: $isOn) { Text(title) }
                .toggleStyle(.switch)
                .accessibilityHint(shown ?? "")
                .disabled(!enabled)
        }
        .accessibilityIdentifier(identifier ?? "")
    }
}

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

/// `ListPreference`: tapping opens the single-choice dialog; picking an entry commits and
/// closes it. The summary is Android's `%s` (the entry) or a formatted string.
struct EhListPreference<Value: Hashable>: View {
    let title: String
    let entries: [(label: String, value: Value)]
    @Binding var selection: Value
    /// The summary for the current entry; defaults to the entry itself (`%s`).
    var summary: ((String) -> String)?
    var identifier: String?
    var enabled = true
    @Environment(\.ehDialogs) private var dialogs

    private var currentLabel: String {
        entries.first { $0.value == selection }?.label ?? ""
    }

    var body: some View {
        let text = summary?(currentLabel) ?? currentLabel
        EhPreference(title: title, summary: text, identifier: identifier, enabled: enabled) {
            let values = entries.map(\.value)
            dialogs?.present(EhListDialog(title: title, items: entries.map(\.label),
                                          checked: values.firstIndex(of: selection),
                                          buttons: [EhDialogButton("取消")]) { index in
                selection = values[index]
            })
        }
    }
}

/// `SeekBarPreference` (`preference_widget_seekbar`): the title, then a full-width bar
/// with no value label. Disabled while its dependency is off.
struct EhSeekBarPreference: View {
    let title: String
    let range: ClosedRange<Int>
    @Binding var value: Int
    var identifier: String?
    /// What VoiceOver and tests read; Android shows no value.
    var accessibilityValue: (Int) -> String = { "\($0)" }
    var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .padding(.horizontal, EhPreferenceMetrics.inset)
                .padding(.top, EhPreferenceMetrics.verticalPadding)
                .accessibilityHidden(true)
            EhSeekBar(range: range, value: $value, enabled: enabled, title: title,
                      accessibilityValue: accessibilityValue(value))
                .frame(height: 20)
                .padding(.horizontal, EhPreferenceMetrics.seekBarInset - EhSeekBarMetrics.thumbSlop)
                .padding(.bottom, 15)
                .accessibilityIdentifier(identifier ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(enabled ? 1 : 0.38)
    }
}

private enum EhSeekBarMetrics {
    /// The thumb image is wider than its 12 pt dot, so it is easier to grab.
    static let thumbSlop: CGFloat = 10
}

#if canImport(UIKit)
/// AppCompat `SeekBar`: a 2 pt track, accent progress and a 12 pt accent thumb. A UIKit
/// slider, so a vertical drag that starts on the bar still scrolls the page.
private struct EhSeekBar: UIViewRepresentable {
    let range: ClosedRange<Int>
    @Binding var value: Int
    let enabled: Bool
    let title: String
    let accessibilityValue: String
    @Environment(\.ehPalette) private var palette

    func makeUIView(context: Context) -> EhSeekBarSlider {
        let slider = EhSeekBarSlider()
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return slider
    }

    func updateUIView(_ slider: EhSeekBarSlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        if !slider.isTracking { slider.value = Float(min(max(value, range.lowerBound), range.upperBound)) }
        slider.isEnabled = enabled
        let accent = EhColor.accent.uiColor(palette)
        slider.minimumTrackTintColor = accent
        slider.maximumTrackTintColor = EhColor.drawableSecondary.uiColor(palette)
        slider.setThumb(accent)
        slider.accessibilityLabel = title
        slider.accessibilityValue = accessibilityValue
        // The hosted slider does not report its disabled state by itself.
        slider.accessibilityTraits = enabled ? .adjustable : [.adjustable, .notEnabled]
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject {
        var parent: EhSeekBar
        init(parent: EhSeekBar) { self.parent = parent }

        @objc func changed(_ slider: UISlider) {
            // Whole steps, as Android's SeekBar has.
            let stepped = Int(slider.value.rounded())
            slider.value = Float(stepped)
            if stepped != parent.value { parent.value = stepped }
        }
    }
}

final class EhSeekBarSlider: UISlider {
    private var thumbColor: UIColor?

    func setThumb(_ color: UIColor) {
        guard color != thumbColor else { return }
        thumbColor = color
        let side = 12 + 2 * EhSeekBarMetrics.thumbSlop
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: EhSeekBarMetrics.thumbSlop, y: EhSeekBarMetrics.thumbSlop,
                                        width: 12, height: 12)).fill()
        }
        setThumbImage(image, for: .normal)
        setThumbImage(image, for: .highlighted)
        setThumbImage(image, for: .disabled)
    }

    /// Only the thumb takes touches. A UIControl that takes a touch keeps the scroll view
    /// from panning, so a drag that starts on the bar elsewhere scrolls the page.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let thumb = thumbRect(forBounds: bounds, trackRect: trackRect(forBounds: bounds), value: value)
        return thumb.insetBy(dx: -8, dy: -8).contains(point)
    }

    /// Android's 2 pt track instead of UIKit's 4.
    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let rect = super.trackRect(forBounds: bounds)
        return CGRect(x: rect.minX, y: bounds.midY - 1, width: rect.width, height: 2)
    }
}
#else
private struct EhSeekBar: View {
    let range: ClosedRange<Int>
    @Binding var value: Int
    let enabled: Bool
    let title: String
    let accessibilityValue: String

    var body: some View {
        Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text(title) }
            .labelsHidden()
            .tint(EhColor.accent)
            .disabled(!enabled)
            .accessibilityValue(accessibilityValue)
    }
}
#endif
