import Combine
import UIKit
import WebKit

/// One browser tab. Exposed to extensions through WKWebExtensionTab.
@MainActor
final class BrowserTab: NSObject, ObservableObject, WKWebExtensionTab, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    weak var model: BrowserModel?
    @Published var title: String = ""
    @Published var url: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    private var observations: [NSKeyValueObservation] = []

    init(model: BrowserModel, configuration: WKWebViewConfiguration) {
        self.model = model
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.title = wv.title ?? "" }
            },
            webView.observe(\.url) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.url = wv.url }
            },
            webView.observe(\.canGoBack) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoForward = wv.canGoForward }
            },
        ]
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    // MARK: WKUIDelegate: open target=_blank links in a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            model?.newTab(url: url)
        }
        return nil
    }

    // MARK: WKWebExtensionTab
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { model?.window }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { model?.tabs.firstIndex(of: self) ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func isSelected(for context: WKWebExtensionContext) -> Bool { model?.activeTab === self }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }

    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        model?.activate(self)
        completionHandler(nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        model?.close(self)
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        load(url)
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if fromOrigin { webView.reloadFromOrigin() } else { webView.reload() }
        completionHandler(nil)
    }

    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        webView.goBack()
        completionHandler(nil)
    }

    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        webView.goForward()
        completionHandler(nil)
    }
}

/// The single browser window, exposed to extensions through WKWebExtensionWindow.
@MainActor
final class BrowserWindow: NSObject, WKWebExtensionWindow {
    weak var model: BrowserModel?

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { model?.tabs ?? [] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { model?.activeTab }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }

    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(nil)
    }
}
