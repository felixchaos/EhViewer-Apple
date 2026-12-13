//
//  EhEventPane.swift
//  ehviewer apple
//
//  显示E站事件 (show_eh_events): the site's `#eventpane` in a dialog. SplashActivity requests
//  news.php once per launch when the setting is on, which is also the visit that collects the
//  daily "dawn of a new day" reward; EhEngine hands the pane of a gallery detail or home.php
//  page to the same EhApplication.showEventPane. Settings.getShowEhEvents is the switch AND a
//  signed-in account, checked both before the request and before showing.
//

import SwiftUI
import EhAPI
import EhParser
import EhSettings

@MainActor
@Observable
final class EhEventPane {
    static let shared = EhEventPane()

    struct Pane: Identifiable {
        let id = UUID()
        let message: AttributedString
    }

    /// Android stacks one AlertDialog per pane; the first one is on screen.
    private(set) var queue: [Pane] = []
    var current: Pane? { queue.first }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// Settings.getShowEhEvents: `show_eh_events && isLogin()`.
    static var isEnabled: Bool {
        guard AppSettings.shared.showEhEvents else { return false }
        let account = AccountProfileStore.shared
        account.synchronize()
        return account.isSignedIn
    }

    /// EhApplication.showEventPane(html).
    func show(html: String?) {
        guard Self.isEnabled, let html else { return }
        let message = EhEventParser.message(fromPaneHTML: html)
        guard !message.characters.isEmpty else { return }
        queue.append(Pane(message: message))
    }

    func dismiss(_ pane: Pane) {
        queue.removeAll { $0.id == pane.id }
    }

    /// SplashActivity.onCreate → signInNews, once per process. The request runs off the main
    /// actor and never holds up the first screen; the dialog appears when it answers.
    func startAtLaunch() {
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(forName: .ehEventPaneReceived, object: nil,
                                                          queue: .main) { note in
            let html = note.userInfo?["html"] as? String
            MainActor.assumeIsolated { EhEventPane.shared.show(html: html) }
        }
        guard Self.isEnabled else { return }
        Task {
            let html = await Self.newsEventPane()
            show(html: html)
        }
    }

    /// EhEngine.getEhNews + EhNewsDetail.getEventPane. A failure shows nothing, as
    /// SignNewsListener.onFailure does.
    private nonisolated static func newsEventPane() async -> String? {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if await EhOfflineUIFixture.enabled {
            // The offline fixture never reaches the site.
            guard let body = await EhOfflineUIFixture.ehEventNewsPage else { return nil }
            return EhEventParser.newsEventPane(body)
        }
        #endif
        guard let news = try? await EhAPI.shared.getEhNews() else { return nil }
        return EhEventParser.newsEventPane(news.rawHtml)
    }
}

/// showEventPane's AlertDialog: the pane as the message (Html.fromHtml, links tappable) and
/// android.R.string.ok. A tap outside cancels it, as an AlertDialog's does.
struct EhEventPaneDialog: View {
    let pane: EhEventPane.Pane
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var openedLink: URL?
    #endif

    var body: some View {
        let close = { EhEventPane.shared.dismiss(pane) }
        let dialog = EhMessageDialog(attributedMessage: pane.message, identifier: "eh-event-dialog",
                                     buttons: [EhDialogButton("确定", identifier: "eh-event-ok", action: close)],
                                     onCancel: close)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            // A tapped link is recorded instead of opening Safari, which would reach the network.
            dialog
                .environment(\.openURL, OpenURLAction { url in
                    openedLink = url
                    return .handled
                })
                .overlay(alignment: .top) {
                    if let openedLink {
                        Text(openedLink.absoluteString)
                            .font(.caption2)
                            .accessibilityIdentifier("eh-event-fixture-opened")
                            .allowsHitTesting(false)
                    }
                }
        } else {
            dialog
        }
        #else
        dialog
        #endif
    }
}
