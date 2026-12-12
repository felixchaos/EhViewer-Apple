//
//  EhAndroidControls.swift
//  ehviewer apple
//
//  AppCompat's switch and check box, shared by the preference pages and the search panel.
//  The radio button is EhRadioMark (EhAlertDialog.swift).
//

import SwiftUI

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
