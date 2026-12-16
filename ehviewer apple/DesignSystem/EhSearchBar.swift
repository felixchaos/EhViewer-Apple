//
//  EhSearchBar.swift
//  ehviewer apple
//
//  统一的搜索框
//
//  此前各页各写各的：首页是自绘胶囊，收藏/下载/历史用 `.searchable`。
//  这带来两个问题：
//
//    1. 样式不统一 —— 同一个 App 里有两种搜索框
//    2. iOS 26 的 `.searchable` 把搜索栏放在**屏幕底部**，于是它和浮起导航条
//       重叠，键盘弹出后也没有收起的落点
//
//  标签 token 用 UIKit 的 `UISearchTextField` 而不是自己拼「chip 行 + 输入框」：
//  它原生支持 token 与文本混排，且退格键的语义已经是对的 ——
//  光标在文本里时删字符，文本删空后再退格才删掉前一个 token。
//  自己实现这套光标语义很容易在中文输入法的 marked text 上出错。
//

import SwiftUI
import EhSettings

#if canImport(UIKit)
import UIKit
#endif

// MARK: - 搜索框

struct EhSearchBar: View {
    @Binding var text: String
    /// 已确定的标签，显示为可整体删除的 token
    @Binding var tokens: [String]

    var placeholder: String = "搜索标签或标题"
    var showsCancelButton: Bool = true
    var showsClearForEmpty: Bool = false
    var acceptsInput = true
    var allowsProgrammaticFocus = true
    var fieldAccessibilityID: String? = nil

    /// 聚焦状态。这里用普通 Binding 而不是 @FocusState.Binding：
    /// iOS 侧的焦点由 UISearchTextField 自己持有，而 @FocusState.Binding
    /// 在 UIViewRepresentable 的 delegate 回调里赋值会被 SwiftUI 丢掉，
    /// 表现为「取消」按钮不出现、右侧图标不让位。
    @Binding var isFocused: Bool

    /// 右侧附加按钮（标签选择器、高级搜索等）。聚焦时让位给「取消」。
    var trailingButtons: [(symbol: String, action: () -> Void)] = []
    var onSubmit: () -> Void = {}
    var onClear: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    #if !os(iOS)
    @FocusState private var macFocus: Bool
    #endif

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(EhColor.textTertiary)

                #if os(iOS)
                if acceptsInput {
                    EhTokenSearchField(
                        text: $text,
                        tokens: $tokens,
                        placeholder: placeholder,
                        accessibilityID: fieldAccessibilityID,
                        isFocused: $isFocused,
                        allowsProgrammaticFocus: allowsProgrammaticFocus,
                        onSubmit: onSubmit
                    )
                    .frame(height: 24)
                } else {
                    // Keep the retained page's geometry, not its native input
                    // view. Hidden SwiftUI wrappers may still expose UIKit
                    // fields to focus and accessibility.
                    Color.clear.frame(height: 24).accessibilityHidden(true)
                }
                #else
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .disabled(!acceptsInput)
                    .accessibilityHidden(!acceptsInput)
                    .focused($macFocus)
                    .onSubmit(onSubmit)
                    .onChange(of: macFocus) { _, v in isFocused = v }
                    .onChange(of: isFocused && acceptsInput, initial: true) { _, v in macFocus = v }
                #endif

                if !text.isEmpty || !tokens.isEmpty {
                    Button {
                        if let onClear { onClear() }
                        else {
                            text = ""
                            tokens = []
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(EhColor.textTertiary)
                    }
                    .buttonStyle(.plain)
                } else if showsClearForEmpty {
                    Button("清除搜索", systemImage: "xmark.circle.fill") { onClear?() }
                        .labelStyle(.iconOnly)
                        .font(.system(size: 15))
                        .foregroundStyle(EhColor.textTertiary)
                        .buttonStyle(.plain)
                }

                if !isFocused {
                    ForEach(Array(trailingButtons.enumerated()), id: \.offset) { _, item in
                        Button(action: item.action) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 15))
                                .foregroundStyle(EhColor.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background {
                Capsule().fill(EhColor.controlHighlight)
            }
            .overlay {
                // A focused field is outlined in `colorAccent`, like an activated
                // Android text field; a blinking caret alone is easy to miss.
                if isFocused {
                    Capsule().strokeBorder(EhColor.accent.opacity(0.5), lineWidth: 1)
                }
            }

            if showsCancelButton && isFocused {
                Button("取消") {
                    isFocused = false
                    if let onCancel { onCancel() }
                    else { text = "" }
                }
                .font(EhFont.body)
                .foregroundStyle(EhColor.accent)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, EhSpacing.page)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.2), value: isFocused)
    }
}

// MARK: - 带 token 的输入框 (iOS)

#if os(iOS)

/// 包一层 `UISearchTextField`，把它的 token 能力接进 SwiftUI。
///
/// SwiftUI 的 TextField 没有 token 概念，自绘「chip 行 + 输入框」则要自己实现
/// 光标语义（文本删空后退格删 token）和中文输入法的 marked text 处理，
/// 而这些 UISearchTextField 早就做对了。
struct EhTokenSearchField: UIViewRepresentable {
    @Binding var text: String
    @Binding var tokens: [String]
    let placeholder: String
    let accessibilityID: String?
    @Binding var isFocused: Bool
    var allowsProgrammaticFocus: Bool
    var onSubmit: () -> Void
    /// Read where the field is built, in its parent's body: the parent then runs again when a
    /// tag database is installed and hands over a field that differs, so `updateUIView` runs and
    /// gives the tokens their translated names.
    private let tagDatabaseGeneration = EhTagDatabase.shared.loadGeneration

    func makeUIView(context: Context) -> NativeField {
        let field = NativeField()
        context.coordinator.attach(field)
        field.focusCoordinator = context.coordinator
        field.placeholder = placeholder
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.font = .systemFont(ofSize: 15)
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.clearButtonMode = .never          // 清除按钮由 SwiftUI 侧统一绘制
        // UISearchTextField 自带一枚放大镜。这里的图标由 SwiftUI 侧统一绘制
        // （macOS 分支没有 UISearchTextField，两端要长得一样），把内置的关掉，
        // 否则会并排出现两个放大镜。
        field.leftView = nil
        field.leftViewMode = .never
        // token 多了要能横向拖动查看。UISearchTextField 继承自 UITextField，
        // 默认只在编辑时随光标滚动；这里放开滚动并允许拖拽，
        // 未聚焦时也能左右划着看完整条件。
        field.adjustsFontSizeToFitWidth = false
        field.allowsDeletingTokens = true
        if let scroll = field.subviews.compactMap({ $0 as? UIScrollView }).first {
            scroll.isScrollEnabled = true
            scroll.alwaysBounceHorizontal = true
            scroll.showsHorizontalScrollIndicator = false
        }
        field.delegate = context.coordinator
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textChanged(_:)),
            for: .editingChanged
        )
        // token 被整体删除时也要同步回 SwiftUI
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.tokensChanged(_:)),
            for: .allEditingEvents
        )
        return field
    }

    func updateUIView(_ field: NativeField, context: Context) {
        context.coordinator.parent = self

        field.accessibilityIdentifier = accessibilityID
        if field.placeholder != placeholder { field.placeholder = placeholder }

        // The field shows an input method's composition its own way, so it is compared by the
        // text it stands for: only a text that differs from that came from outside (a picked
        // suggestion, a cleared draft).
        if Self.logicalText(of: field) != text {
            context.coordinator.replaceText(of: field, with: text)
        }

        // 只在内容真的不同时重建 token，否则每次 body 求值都会打断输入。
        // 显示名也要比：标签库加载完成前建的 token 没有中文，库就绪后要换上译名。
        let current = field.tokens.compactMap { $0.representedObject as? String }
        let names = tokens.map(Self.displayName(for:))
        let shown = context.coordinator.tokenNames
        if current != tokens || zip(tokens, names).contains(where: { shown[$0] != $1 }) {
            field.tokens = zip(tokens, names).map { tag, name in
                let token = UISearchToken(icon: nil, text: name)
                token.representedObject = tag
                return token
            }
            context.coordinator.tokenNames = Dictionary(zip(tokens, names), uniquingKeysWith: { first, _ in first })
        }

        context.coordinator.applyHostFocus(to: field)
    }

    static func dismantleUIView(_ field: NativeField, coordinator: Coordinator) {
        coordinator.detach(field)
        field.focusCoordinator = nil
        field.delegate = nil
        field.removeTarget(coordinator, action: nil, for: .allEvents)
        if field.isFirstResponder { field.resignFirstResponder() }
    }

    final class NativeField: UISearchTextField {
        weak var focusCoordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { focusCoordinator?.fieldEnteredWindow(self) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    /// The text the field stands for: its own text, with an input method's composition free of
    /// its display spaces (`GallerySearchQuery.textWithoutCompositionSpaces`).
    fileprivate static func logicalText(of field: UISearchTextField) -> String {
        let text = field.text ?? ""
        guard let marked = field.markedTextRange else { return text }
        // Tokens come before the text and are not part of it.
        let start = field.textualRange.start
        let range = NSRange(location: field.offset(from: start, to: marked.start),
                            length: field.offset(from: marked.start, to: marked.end))
        return GallerySearchQuery.textWithoutCompositionSpaces(text, marked: range)
    }

    /// token 上的显示名。完整值仍留在 representedObject 里。
    ///
    /// 优先用中文翻译——那是用户在建议列表里认出来并点下去的那个词。
    /// 没有翻译时保留命名空间：此前剥掉了命名空间，`f:machine` 与手打的
    /// `machine` 都显示成「machine」，两枚 token 长得一模一样，
    /// 看起来就像同一个标签加了两遍。
    private static func displayName(for tag: String) -> String {
        let normalized = tag.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        let bare = normalized.replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "$", with: "")
        if let zh = EhTagDatabase.shared.getTranslation(bare), zh != bare {
            return zh
        }
        return bare
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: EhTokenSearchField
        /// token 上显示的名字，按标签值索引 (UISearchToken 不提供读取)
        var tokenNames: [String: String] = [:]
        private weak var attachedField: NativeField?
        private var lastPresentedHostFocus: Bool?
        private var focusOnAttachment = false

        init(parent: EhTokenSearchField) { self.parent = parent }

        func attach(_ field: NativeField) {
            attachedField = field
            lastPresentedHostFocus = nil
            focusOnAttachment = false
        }

        func detach(_ field: NativeField) {
            guard attachedField === field else { return }
            attachedField = nil
            focusOnAttachment = false
        }

        func applyHostFocus(to field: NativeField) {
            let requested = parent.isFocused
            let previous = lastPresentedHostFocus
            guard requested != previous else { return }
            lastPresentedHostFocus = requested
            focusOnAttachment = false
            if requested && parent.allowsProgrammaticFocus && !field.isFirstResponder {
                if field.window == nil { focusOnAttachment = true }
                else { field.becomeFirstResponder() }
            } else if !requested && previous == true && field.isFirstResponder {
                // Only a presented true-to-false change is a dismiss command.
                // A false render while UIKit is publishing begin-editing is an
                // old observation, not permission to take focus away.
                field.resignFirstResponder()
            }
        }

        func fieldEnteredWindow(_ field: NativeField) {
            guard attachedField === field, focusOnAttachment else { return }
            focusOnAttachment = false
            if parent.isFocused && parent.allowsProgrammaticFocus && !field.isFirstResponder {
                field.becomeFirstResponder()
            }
        }

        /// The model's text is being put in the field: its editing events are not the user's.
        private var isReplacingText = false

        /// Puts the model's text in the field. A composition in progress is ended first, so the
        /// new text does not become part of it.
        func replaceText(of field: UISearchTextField, with text: String) {
            isReplacingText = true
            defer { isReplacingText = false }
            let composing = field.markedTextRange != nil
            if composing { field.unmarkText() }
            field.text = text
            let end = field.endOfDocument
            field.selectedTextRange = field.textRange(from: end, to: end)
            EhDiagnostics.log("search field: text replaced from outside, composing=\(composing)")
        }

        @objc func textChanged(_ field: UISearchTextField) {
            guard !isReplacingText else { return }
            parent.text = EhTokenSearchField.logicalText(of: field)
        }

        @objc func tokensChanged(_ field: UISearchTextField) {
            let values = field.tokens.compactMap { $0.representedObject as? String }
            if values != parent.tokens {
                parent.tokens = values
            }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            synchronizeFocus(of: textField)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            synchronizeFocus(of: textField)
        }

        // The field can already have lost focus by the next SwiftUI update.
        // Publish its current state, not a queued begin-editing event.
        private func synchronizeFocus(of field: UITextField) {
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, self.attachedField === field, field.window != nil else { return }
                let actual = field.isFirstResponder
                if self.parent.isFocused != actual { self.parent.isFocused = actual }
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.onSubmit()
            return true
        }
    }
}

#endif
