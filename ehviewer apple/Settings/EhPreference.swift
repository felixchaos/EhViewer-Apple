//
//  EhPreference.swift
//  ehviewer apple
//
//  Android's preference rows (androidx PreferenceFragmentCompat with the
//  `com.hippo.preference.*` classes) as SwiftUI views: one list per settings
//  page, rows separated by thin dividers, no category headers
//  (docs/android-spec/settings.md §1.6). Sizes are Android dp, measured on the
//  emulator screenshots (shots/android/index.md): one-line rows 54, two-line
//  rows 73, text inset 16 (24 from sw600dp, `ehPreferenceInset`).
//

import SwiftUI

/// Page-local metrics of Android's preference screens.
enum EhPreferenceMetrics {
    /// One-line row height (141 px at 2.625).
    static let oneLineHeight: CGFloat = 54
    static let verticalPadding: CGFloat = 16
    /// SwitchCompat (`preference_widget_fixed_switch`): its thumb ends 20 inside the row's
    /// text inset, 36 from the edge on a phone and 44 from sw600dp (tablet shot 15).
    static let switchTrailingBeyondInset: CGFloat = 20
    /// The seek bar's track starts 16 inside the row's text inset on both sides (the
    /// SeekBar's own padding): 32 from the edges on a phone, 40 from sw600dp.
    static let seekBarTrackBeyondInset: CGFloat = 16
    // The settings headers' row height and title inset depend on the window:
    // EhWindowMetrics.preferenceHeaderHeight / preferenceHeaderTitleInset.
}

extension View {
    /// `listPreferredItemPaddingLeft/Right` (`abc_list_item_padding_horizontal_material`):
    /// 16, 24 from sw600dp. The text inset of every preference row and page note.
    func ehPreferenceInset(_ edges: Edge.Set = .all) -> some View {
        modifier(EhPreferenceInset(edges: edges))
    }
}

private struct EhPreferenceInset: ViewModifier {
    let edges: Edge.Set
    @Environment(\.ehWindowMetrics) private var windowMetrics
    func body(content: Content) -> some View {
        content.padding(edges, windowMetrics.toolbarContentInset)
    }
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

/// The frame every row shares: the list's text inset (16, 24 from sw600dp), 16 above and
/// below, at least one line high. `trailingBeyondInset` widens the end inset (a switch).
private struct EhPreferenceRowFrame: ViewModifier {
    var trailingBeyondInset: CGFloat = 0
    @Environment(\.ehWindowMetrics) private var windowMetrics
    func body(content: Content) -> some View {
        content
            .padding(.leading, windowMetrics.toolbarContentInset)
            .padding(.trailing, windowMetrics.toolbarContentInset + trailingBeyondInset)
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
            .modifier(EhPreferenceRowFrame(trailingBeyondInset: EhPreferenceMetrics.switchTrailingBeyondInset))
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
    @Environment(\.ehWindowMetrics) private var windowMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .ehPreferenceInset(.horizontal)
                .padding(.top, EhPreferenceMetrics.verticalPadding)
                .accessibilityHidden(true)
            // The bar's track starts 14 into the control.
            EhSeekBar(range: range, value: $value, isEnabled: enabled, thumbOnly: true,
                      accessibilityLabel: title, accessibilityValue: accessibilityValue(value))
                .frame(height: 20)
                .padding(.horizontal, windowMetrics.toolbarContentInset + EhPreferenceMetrics.seekBarTrackBeyondInset - 14)
                .padding(.bottom, 15)
                .accessibilityIdentifier(identifier ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(enabled ? 1 : 0.38)
    }
}
