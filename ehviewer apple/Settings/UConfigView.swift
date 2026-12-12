//
//  UConfigView.swift
//  ehviewer apple
//
//  UConfigActivity (activity_u_config.xml): the site's uconfig.php in a web view that carries
//  the app's cookies, under the Toolbar titled EHentai 设置 whose check (`v_check_dark_x24`,
//  menu/activity_u_config.xml) presses the page's own Apply button. A ProgressView sits over
//  the page while it loads, and the page opens with the apply_tip snackbar. Leaving it, the
//  page's cookies return to the app's store for both sites, as Android's onDestroy does.
//

import SwiftUI
import WebKit
import EhCookie
import EhSettings

struct UConfigView: View {
    @State private var model = UConfigPage()

    var body: some View {
        ZStack {
            UConfigWebView(model: model)
            if model.isLoading { EhProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground)
        .ehPushedPageHeader("EHentai 设置") {
            Button { model.apply() } label: { EhDrawableIcon("v_check_dark_x24") }
                .accessibilityLabel("应用")
                .accessibilityIdentifier("uconfig-apply")
        }
        // Snackbar.make(webView, R.string.apply_tip, LENGTH_LONG)
        .onAppear { EhToast.info("点击右上角的对勾来保存设置") }
    }
}

@MainActor @Observable
final class UConfigPage: NSObject, WKNavigationDelegate {
    var isLoading = true
    /// `loaded`: the check does nothing until the page has finished once.
    private var loaded = false
    @ObservationIgnored private weak var webView: WKWebView?

    static var url: URL {
        let host = GallerySiteSession.effectiveSite == .exHentai ? "exhentai.org" : "e-hentai.org"
        return URL(string: "https://\(host)/uconfig.php")!
    }

    /// Cookies the page must not hand back: the session is the app's own, and the app writes
    /// its uconfig cookie from its settings (EhConfigSync).
    private static let appOwnedCookies: Set<String> = [
        EhCookieManager.keyIPBMemberId, EhCookieManager.keyIPBPassHash, EhCookieManager.keyIgneous,
        EhCookieManager.keyUConfig,
    ]

    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        #if os(iOS)
        view.isOpaque = false
        #endif
        webView = view
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            // No site in the offline fixture: a local stand-in with the page's Apply button.
            view.loadHTMLString(#"<html><body><h3>uconfig</h3><div id="apply"><input type="submit" value="Apply"></div></body></html>"#,
                                baseURL: nil)
            return view
        }
        #endif
        let url = Self.url
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        let store = configuration.websiteDataStore.httpCookieStore
        Task {
            for cookie in cookies { await store.setCookie(cookie) }
            view.load(URLRequest(url: url))
        }
        return view
    }

    /// UConfigActivity.apply: clicks the page's own Apply button.
    func apply() {
        guard loaded else { return }
        webView?.evaluateJavaScript(#"document.getElementById("apply").children[0].click();"#)
    }

    func tearDown(_ view: WKWebView) {
        view.navigationDelegate = nil
        view.stopLoading()
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return }
        #endif
        view.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            Task { @MainActor in
                let manager = EhCookieManager.shared
                for cookie in cookies where !Self.appOwnedCookies.contains(cookie.name) {
                    // Shared between e-hentai and exhentai, as Android stores them for both.
                    manager.setCookie(name: cookie.name, value: cookie.value, domain: EhCookieManager.domainEhentai)
                    manager.setCookie(name: cookie.name, value: cookie.value, domain: EhCookieManager.domainExhentai)
                }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in isLoading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            isLoading = false
            loaded = true
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in isLoading = false }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in isLoading = false }
    }
}

#if os(iOS)
private struct UConfigWebView: UIViewRepresentable {
    let model: UConfigPage
    func makeUIView(context: Context) -> WKWebView { model.makeWebView() }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        (view.navigationDelegate as? UConfigPage)?.tearDown(view)
    }
}
#else
private struct UConfigWebView: NSViewRepresentable {
    let model: UConfigPage
    func makeNSView(context: Context) -> WKWebView { model.makeWebView() }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
        (view.navigationDelegate as? UConfigPage)?.tearDown(view)
    }
}
#endif
