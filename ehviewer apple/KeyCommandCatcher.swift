#if os(iOS)
import SwiftUI
import UIKit

/// Platform keyboard input, normalized before reaching the reader session.
enum ReaderKeyAction: String {
    case pageUp, pageDown, nextPage, firstPage, lastPage, dismiss
    case arrowLeft, arrowRight, arrowUp, arrowDown
}

struct KeyCommandCatcher: UIViewRepresentable {
    let enabled: Bool
    let restoration: UInt64
    let onKey: (ReaderKeyAction) -> Void

    func makeUIView(context: Context) -> KeyCommandView {
        KeyCommandView()
    }

    func updateUIView(_ view: KeyCommandView, context: Context) {
        view.configure(enabled: enabled, restoration: restoration, onKey: onKey)
    }

    static func dismantleUIView(_ view: KeyCommandView, coordinator: Void) {
        view.configure(enabled: false, restoration: 0, onKey: nil)
    }
}

final class KeyCommandView: UIView {
    private var onKey: ((ReaderKeyAction) -> Void)?
    private var enabled = false
    private var restoration: UInt64 = 0
    private var focusRequest: UInt64 = 0
    // The responder is not text input. An empty input view also keeps a
    // reader picker from presenting a fallback software keyboard.
    private let emptyInputView = UIView(frame: .zero)
    override var inputView: UIView? { emptyInputView }
    override var canBecomeFirstResponder: Bool { enabled && window?.isKeyWindow == true }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey(_:)),
                                               name: UIWindow.didBecomeKeyNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configure(enabled: Bool, restoration: UInt64, onKey: ((ReaderKeyAction) -> Void)?) {
        self.onKey = onKey
        guard self.enabled != enabled || self.restoration != restoration else { return }
        self.enabled = enabled
        self.restoration = restoration
        EhDiagnostics.event("keyCommand.enabled", "\(enabled)")
        focusRequest &+= 1
        if enabled {
            claimFocus()
        } else if isFirstResponder {
            resignFirstResponder()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        focusRequest &+= 1
        claimFocus()
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        guard let keyWindow = notification.object as? UIWindow, keyWindow === window else { return }
        claimFocus()
    }

    private func claimFocus() {
        EhDiagnostics.count("KeyCommand.claimFocus")
        guard canBecomeFirstResponder, !isFirstResponder, let window else { return }
        focusRequest &+= 1
        let request = focusRequest
        // Let the owning view finish updating. A closed reader or a new
        // presentation invalidates the claim rather than stealing focus.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window, self.focusRequest == request,
                  self.canBecomeFirstResponder, !self.isFirstResponder else { return }
            EhDiagnostics.event("keyCommand.focus", "claims first responder")
            _ = self.becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        enabled ? Self.registeredCommands() : nil
    }

    private static func registeredCommands() -> [UIKeyCommand] {
        let inputs: [(String, ReaderKeyAction)] = [
            (UIKeyCommand.inputLeftArrow, .arrowLeft),
            (UIKeyCommand.inputRightArrow, .arrowRight),
            (UIKeyCommand.inputUpArrow, .arrowUp),
            (UIKeyCommand.inputDownArrow, .arrowDown),
            (UIKeyCommand.inputPageUp, .pageUp),
            (UIKeyCommand.inputPageDown, .pageDown),
            (UIKeyCommand.inputHome, .firstPage),
            (UIKeyCommand.inputEnd, .lastPage),
            (UIKeyCommand.inputEscape, .dismiss),
            (" ", .nextPage),
            ("\r", .nextPage),
        ]
        return inputs.map { input, action in
            let command = UIKeyCommand(action: #selector(handleKey(_:)), input: input,
                                       modifierFlags: [], propertyList: action.rawValue)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func handleKey(_ sender: UIKeyCommand) {
        guard enabled, isFirstResponder, window?.isKeyWindow == true,
              let raw = sender.propertyList as? String, let action = ReaderKeyAction(rawValue: raw) else { return }
        onKey?(action)
    }

    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    /// Exercise UIKit's current responder chain. This dispatch does not emulate HID.
    @discardableResult
    static func sendToCurrentResponder(_ input: String) -> Bool {
        guard let command = registeredCommands().first(where: { $0.input == input }) else { return false }
        return UIApplication.shared.sendAction(#selector(handleKey(_:)), to: nil, from: command, for: nil)
    }
    #endif
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
struct ReaderResponderProbe: View {
    let surface: String

    var body: some View {
        if EhOfflineUIFixture.enabled && ProcessInfo.processInfo.environment["EH_FIXTURE_READER_RESPONDER"] == "1" {
            HStack(spacing: 12) {
                Button("Probe previous") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputPageUp) }
                    .accessibilityIdentifier("reader-responder-\(surface)-previous")
                Button("Probe next") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputPageDown) }
                    .accessibilityIdentifier("reader-responder-\(surface)-next")
                Button("Probe Escape") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputEscape) }
                    .accessibilityIdentifier("reader-responder-\(surface)-escape")
            }
            .font(.caption)
            .padding(7)
            .background(.black)
        }
    }
}
#endif
#endif
