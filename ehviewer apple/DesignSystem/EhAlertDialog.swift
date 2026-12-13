//
//  EhAlertDialog.swift
//  ehviewer apple
//
//  Android's AlertDialog, the app's one dialog (AlertDialog.Builder, EditTextDialogBuilder,
//  setItems / setSingleChoiceItems, ProgressDialog): a 2dp card on `colorBackgroundFloating`
//  358dp wide on a phone and 548dp on a tablet (EhWindowMetrics.dialogWidth), 24dp paddings, a 20sp title, a 16sp message in `textColorPrimary`,
//  upper-case `colorPrimary` buttons at the end, over the whole window dimmed to 60 % black
//  (shots android/light 24, 30, 32, 40, 41). A tap outside cancels it, as Android's
//  `setCanceledOnTouchOutside` default does. Shown in the window layer (EhWindowOverlay):
//  by a view's state with `ehWindowOverlay(isPresented:)`, or with `EhDialogPresenter`.
//

import SwiftUI

#if os(macOS)
/// The callers name a UIKit keyboard for the text-field dialog; AppKit has none to choose.
enum UIKeyboardType { case `default`, numberPad }
#endif

/// One of the dialog's buttons, laid out at the end with the positive one last. A neutral
/// button (`setNeutralButton`) sits at the start of the bar instead.
struct EhDialogButton {
    let title: String
    var identifier: String?
    var isEnabled = true
    /// A presented dialog closes before the action, unless the action validates first.
    var dismisses = true
    var isNeutral = false
    let action: () -> Void

    init(_ title: String, identifier: String? = nil, isEnabled: Bool = true, dismisses: Bool = true,
         neutral: Bool = false, action: @escaping () -> Void = {}) {
        self.title = title
        self.identifier = identifier
        self.isEnabled = isEnabled
        self.dismisses = dismisses
        self.isNeutral = neutral
        self.action = action
    }
}

enum EhDialogMetrics {
    /// `abc_dialog_padding_material`.
    static let padding: CGFloat = 24
    static let titleSize: CGFloat = 20
    static let messageSize: CGFloat = 16
    /// A list row (`listPreferredItemHeightSmall`).
    static let rowHeight: CGFloat = 48
    /// `backgroundDimAmount`: white reads #666666 behind the Android dialogs.
    static let dim = 0.6
}

struct EhAlertDialog<Content: View>: View {
    var title: String? = nil
    var identifier: String? = nil
    var buttons: [EhDialogButton] = []
    /// TaskPreference's progress dialog is `setCancelable(false)`.
    var cancelable = true
    /// A tap outside or the escape action, after a presented dialog is dismissed.
    var onCancel: () -> Void = {}
    @ViewBuilder let content: () -> Content
    @Environment(\.ehDialogDismiss) private var dismiss
    @Environment(\.ehWindowMetrics) private var windowMetrics

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(EhDialogMetrics.dim)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: cancel)
                    .accessibilityHidden(true)
                card
                    // Width from the window's qualifiers; the overlay spans that window.
                    .frame(width: min(windowMetrics.dialogWidth, geometry.size.width))
                    .frame(maxHeight: geometry.size.height - 48)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        // A Spinner in the dialog opens its dropdown over the dialog.
        .ehWindowOverlaySublayer()
        .transition(.opacity)
    }

    private func cancel() {
        guard cancelable else { return }
        dismiss?()
        onCancel()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: EhDialogMetrics.titleSize, weight: .medium))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, EhDialogMetrics.padding)
                    .padding(.top, 20)
                    .padding(.bottom, 14)
            }
            content()
            if buttons.isEmpty {
                // A list without buttons ends 8dp under its last row (shot 30).
                Spacer().frame(height: 8)
            } else {
                HStack(spacing: 8) {
                    ForEach(buttons.indices.filter { buttons[$0].isNeutral }, id: \.self) { index in
                        button(buttons[index])
                    }
                    Spacer(minLength: 0)
                    ForEach(buttons.indices.filter { !buttons[$0].isNeutral }, id: \.self) { index in
                        button(buttons[index])
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The elevation shadow belongs to the card, not to every text on it.
        .background {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(EhColor.windowBackground)
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier ?? "")
        .accessibilityAction(.escape, cancel)
    }

    private func button(_ button: EhDialogButton) -> some View {
        Button {
            if button.dismisses { dismiss?() }
            button.action()
        } label: {
            // Widget.AppCompat.Button.ButtonBar.AlertDialog: 14sp medium, all caps.
            Text(button.title.uppercased())
                .font(.system(size: 14, weight: .medium))
                .tracking(1.25)
                .foregroundStyle(EhColor.primary)
                .padding(.horizontal, 12)
                .frame(minWidth: 64, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!button.isEnabled)
        .opacity(button.isEnabled ? 1 : 0.4)
        .accessibilityLabel(button.title)
        .accessibilityIdentifier(button.identifier ?? "")
    }
}

/// AlertDialog.setMessage: the message under the title (or alone, as 清除所有阅读历史？ is).
/// A spanned message (`Html.fromHtml` with LinkMovementMethod) keeps its bold runs and
/// tappable `colorAccent` links.
struct EhMessageDialog: View {
    var title: String? = nil
    let message: AttributedString
    var identifier: String? = nil
    let buttons: [EhDialogButton]
    var onCancel: () -> Void = {}

    init(title: String? = nil, message: String, identifier: String? = nil,
         buttons: [EhDialogButton], onCancel: @escaping () -> Void = {}) {
        self.init(title: title, attributedMessage: AttributedString(message), identifier: identifier,
                  buttons: buttons, onCancel: onCancel)
    }

    init(title: String? = nil, attributedMessage: AttributedString, identifier: String? = nil,
         buttons: [EhDialogButton], onCancel: @escaping () -> Void = {}) {
        self.title = title
        self.message = attributedMessage
        self.identifier = identifier
        self.buttons = buttons
        self.onCancel = onCancel
    }

    var body: some View {
        EhAlertDialog(title: title, identifier: identifier, buttons: buttons, onCancel: onCancel) {
            ScrollView {
                Text(message)
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textPrimary)
                    .tint(EhColor.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, EhDialogMetrics.padding)
                    .padding(.top, title == nil ? EhDialogMetrics.padding : 0)
                    .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// AlertDialog.setIcon + setTitle (abc_alert_dialog_title_material): a 32dp icon, 8dp,
/// then the title. Pass it as an EhListDialog `header` with a nil title.
struct EhDialogIconTitle: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: EhDialogMetrics.titleSize, weight: .medium))
                .foregroundStyle(EhColor.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, EhDialogMetrics.padding)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }
}

/// The CheckBox under a list (ListCheckBoxDialogBuilder, dialog_list_checkbox_builder.xml).
struct EhListDialogCheckBox {
    let title: String
    @Binding var isOn: Bool
    var identifier: String? = nil
}

/// AlertDialog.setItems / setSingleChoiceItems: one 48dp row per item; a tap picks it and
/// closes. `checked` draws the radio buttons of a single-choice list (ListPreference adds 取消).
/// `checkBox` adds ListCheckBoxDialogBuilder's CheckBox under the rows. `icons` are
/// SelectItemWithIconAdapter's drawables, 16dp before each text; `header` is a custom title
/// view (setCustomTitle) drawn in place of the title.
struct EhListDialog: View {
    let title: String?
    let items: [String]
    var icons: [String]? = nil
    var header: AnyView? = nil
    var checked: Int? = nil
    var identifier: String? = nil
    /// Per-row identifiers, in place of `<identifier>-item-<index>`.
    var itemIdentifiers: [String]? = nil
    var buttons: [EhDialogButton] = []
    var checkBox: EhListDialogCheckBox? = nil
    let onSelect: (Int) -> Void
    var onCancel: () -> Void = {}
    @Environment(\.ehDialogDismiss) private var dismiss

    var body: some View {
        EhAlertDialog(title: title, identifier: identifier, buttons: buttons, onCancel: onCancel) {
            if let header { header }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in row(index) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: EhDialogMetrics.rowHeight * 8)
            .fixedSize(horizontal: false, vertical: true)
            if let checkBox { checkBoxRow(checkBox) }
        }
    }

    private func checkBoxRow(_ box: EhListDialogCheckBox) -> some View {
        Button { box.isOn.toggle() } label: {
            HStack(spacing: 12) {
                EhCheckBox(checked: box.isOn)
                Text(box.title)
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: EhDialogMetrics.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // `dialogPreferredPadding` at the sides, `abc_dialog_padding_top_material` below.
        .padding(.horizontal, EhDialogMetrics.padding)
        .padding(.bottom, 10)
        .accessibilityAddTraits(box.isOn ? .isSelected : [])
        .accessibilityValue(box.isOn ? "已选中" : "未选中")
        .accessibilityIdentifier(box.identifier ?? "")
    }

    private func row(_ index: Int) -> some View {
        Button {
            dismiss?()
            onSelect(index)
        } label: {
            // select_dialog_singlechoice_material: the radio 26dp in, the text 27dp after it.
            HStack(spacing: checked == nil ? 16 : 27) {
                if let checked {
                    EhRadioMark(isOn: index == checked)
                }
                if let icons, icons.indices.contains(index) {
                    EhDrawableIcon(icons[index])
                        .foregroundStyle(EhColor.drawablePrimary)
                        .accessibilityHidden(true)
                }
                Text(items[index])
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, checked == nil ? EhDialogMetrics.padding : 26)
            .padding(.trailing, EhDialogMetrics.padding)
            .frame(minHeight: EhDialogMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(items[index])
        .accessibilityAddTraits(index == checked ? .isSelected : [])
        .accessibilityIdentifier(itemIdentifiers?[index] ?? identifier.map { "\($0)-item-\(index)" } ?? "")
    }
}

/// A TextInputLayout (Widget.MaterialComponents.TextInputLayout.FilledBox), in a dialog or a
/// scene's form (the sign-in fields): a tinted box with an underline, the hint inside it and
/// the error under it.
struct EhDialogTextField: View {
    let hint: String
    @Binding var text: String
    var error: String? = nil
    #if os(iOS)
    var keyboard: UIKeyboardType = .default
    #endif
    let identifier: String
    var errorIdentifier: String? = nil
    var focused: FocusState<Bool>.Binding
    /// `app:passwordToggleEnabled`: a password field whose end icon shows or hides the text.
    var passwordVisible: Binding<Bool>? = nil
    var toggleIdentifier: String? = nil
    var onSubmit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            field
                .font(.system(size: EhDialogMetrics.messageSize))
                .foregroundStyle(EhColor.textPrimary)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                #endif
                .focused(focused)
                .onSubmit(onSubmit)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(hint)
                // The text sits under the floated hint (FilledBox: 12 hint line over the text).
                .padding(.top, hintFloats ? 18 : 0)
                .background(alignment: .topLeading) { floatingHint }
                .padding(.leading, 16)
                .padding(.trailing, passwordVisible == nil ? 16 : 0)
                .overlay(alignment: .trailing) { passwordToggle }
                .padding(.trailing, passwordVisible == nil ? 0 : 48)
                .frame(height: 56)
                .background(EhColor.controlHighlight.opacity(0.6))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(error != nil ? EhColor.danger : focused.wrappedValue ? EhColor.primary : EhColor.textSecondary)
                        .frame(height: focused.wrappedValue || error != nil ? 2 : 1)
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(EhColor.danger)
                    .padding(.horizontal, 16)
                    .accessibilityIdentifier(errorIdentifier ?? "")
            }
        }
    }

    /// Material's hint: inside the empty box, it floats to a 12 line at the top once the field
    /// has focus or text, `colorPrimary` while focused (shots 03/04), secondary otherwise.
    private var hintFloats: Bool { focused.wrappedValue || !text.isEmpty }

    private var floatingHint: some View {
        Text(hint)
            .font(.system(size: hintFloats ? 12 : EhDialogMetrics.messageSize))
            .foregroundStyle(error != nil ? EhColor.danger
                             : focused.wrappedValue ? EhColor.primary : EhColor.textSecondary)
            .lineLimit(1)
            .frame(maxHeight: hintFloats ? nil : .infinity, alignment: .leading)
            .offset(y: hintFloats ? -2 : 0)
            .animation(.easeOut(duration: 0.15), value: hintFloats)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var field: some View {
        if let passwordVisible, !passwordVisible.wrappedValue {
            SecureField("", text: $text)
        } else {
            TextField("", text: $text)
        }
    }

    /// The end icon of a password field, 48 wide, `textColorSecondary` like Material's toggle.
    @ViewBuilder
    private var passwordToggle: some View {
        if let passwordVisible {
            Button { passwordVisible.wrappedValue.toggle() } label: {
                Image(systemName: passwordVisible.wrappedValue ? "eye.slash.fill" : "eye.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(EhColor.textSecondary)
                    .frame(width: 48, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 48)
            .accessibilityLabel(passwordVisible.wrappedValue ? "隐藏密码" : "显示密码")
            .accessibilityIdentifier(toggleIdentifier ?? "")
        }
    }
}

/// EditTextDialogBuilder: the title, a filled text field with its hint and error, then the
/// buttons. Android keeps the dialog open to show a validation error under the field.
struct EhTextFieldDialog: View {
    let title: String
    @Binding var text: String
    let hint: String
    var error: String? = nil
    /// Ignored on macOS, which has no software keyboard.
    var keyboard: UIKeyboardType = .default
    let identifier: String
    var fieldIdentifier: String
    let buttons: [EhDialogButton]
    var onCancel: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        EhAlertDialog(title: title, identifier: identifier, buttons: buttons, onCancel: onCancel) {
            field
                .padding(.horizontal, EhDialogMetrics.padding)
                .padding(.bottom, 12)
        }
        .onAppear { focused = true }
    }

    private var field: some View {
        #if os(iOS)
        EhDialogTextField(hint: hint, text: $text, error: error, keyboard: keyboard,
                          identifier: fieldIdentifier, errorIdentifier: "\(identifier)-error",
                          focused: $focused)
        #else
        EhDialogTextField(hint: hint, text: $text, error: error,
                          identifier: fieldIdentifier, errorIdentifier: "\(identifier)-error",
                          focused: $focused)
        #endif
    }
}

/// `TaskPreference`'s progress dialog: not cancelable, a spinner and 请稍候. `message` is
/// another text beside the spinner (ProgressHelper's 数据加载中 … while 导入数据 runs).
struct EhProgressDialog: View {
    /// ProgressDialog.setTitle, when the task names itself (正在清理下载项).
    var title: String? = nil
    var message = "请稍候"

    var body: some View {
        EhAlertDialog(title: title, cancelable: false) {
            HStack(spacing: 24) {
                ProgressView()
                Text(message)
                    .font(.system(size: EhDialogMetrics.messageSize))
                    .foregroundStyle(EhColor.textPrimary)
            }
            .padding(.horizontal, EhDialogMetrics.padding)
            .padding(.top, EhDialogMetrics.padding)
            .padding(.bottom, 16)
        }
    }
}

/// An AppCompat RadioButton: a 20dp ring, `colorControlActivated` with a dot when on.
struct EhRadioMark: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(isOn ? EhColor.accent : EhColor.textSecondary, lineWidth: 2)
            if isOn {
                Circle().fill(EhColor.accent).frame(width: 10, height: 10)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}
