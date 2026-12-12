//
//  EhNewsView.swift
//  ehviewer apple
//
//  E-Hentai 站内新闻 / 活动公告 — 对齐 Android NewsScene
//
//  `getEhNews()` 和 EhEventParser 都早就在了，只是一直没有入口。
//  返回的是一段 HTML 片段，这里用 WebView 原样渲染 —— 公告里有表格、
//  链接和活动倒计时，转成纯文本会丢掉一半信息。
//

import SwiftUI
import EhModels
import EhAPI
import WebKit

struct EhNewsView: View {
    @State private var html: String?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            // A Toolbar page over a web view, like Android's web pages: the circular ProgressView
            // while it loads, ContentLayout's tip (a tap retries) when it fails.
            if isLoading {
                EhProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("读取公告…")
            } else if let errorMessage {
                EhTip(text: errorMessage, identifier: "news-error") { Task { await load() } }
            } else if let html, !html.isEmpty {
                NewsWebView(html: html, dark: colorScheme == .dark)
            } else {
                EhTip(text: "E-Hentai 暂无新公告。", identifier: "news-empty")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground)
        .ehPushedPageHeader("站内公告")
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            html = try await EhAPI.shared.getEhNews().rawHtml
        } catch {
            errorMessage = EhError.localizedMessage(for: error)
        }
        isLoading = false
    }
}

/// 把公告 HTML 片段包一层可读的样式再渲染
private struct NewsWebView {
    let html: String
    /// The page sits on the window background; its text follows the theme.
    let dark: Bool

    var document: String {
        """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          body {
            font-family: -apple-system, "PingFang SC", sans-serif;
            font-size: 16px; margin: 16px; line-height: 1.6;
            color: \(dark ? "#FFFFFF" : "#212121"); background: transparent;
            -webkit-text-size-adjust: 100%;
          }
          a { color: \(dark ? "#80CBC4" : "#009688"); }
          img { max-width: 100%; height: auto; }
          table { width: 100%; border-collapse: collapse; overflow-x: auto; display: block; }
          td, th { padding: 4px 6px; border: 1px solid rgba(128,128,128,.35); }
        </style>
        </head><body>\(html)</body></html>
        """
    }
}

#if os(iOS)
extension NewsWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        webView.loadHTMLString(document, baseURL: URL(string: "https://e-hentai.org/"))
    }
}
#else
extension NewsWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { WKWebView() }

    func updateNSView(_ webView: WKWebView, context: Context) {
        webView.loadHTMLString(document, baseURL: URL(string: "https://e-hentai.org/"))
    }
}
#endif
