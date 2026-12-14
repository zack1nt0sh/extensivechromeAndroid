import SwiftUI
import WebKit

/// An installed, loaded extension.
@MainActor
final class InstalledExtension: Identifiable, ObservableObject {
    let id: String
    let context: WKWebExtensionContext
    let sidePanelPath: String?
    var name: String { context.webExtension.displayName ?? id }
    var icon: UIImage? { context.webExtension.actionIcon(for: CGSize(width: 28, height: 28)) ?? context.webExtension.icon(for: CGSize(width: 28, height: 28)) }

    init(id: String, context: WKWebExtensionContext, sidePanelPath: String?) {
        self.id = id
        self.context = context
        self.sidePanelPath = sidePanelPath
    }
}

/// What the side panel currently shows.
struct SidePanelState: Equatable {
    let extensionID: String
    let url: URL
    let webView: WKWebView
}

/// Popup of an extension's toolbar action.
struct ActionPopup: Identifiable {
    let id = UUID()
    let action: WKWebExtension.Action
}

@MainActor
final class BrowserModel: NSObject, ObservableObject, WKWebExtensionControllerDelegate {
    let controller = WKWebExtensionController()
    let window = BrowserWindow()
    @Published var tabs: [BrowserTab] = []
    @Published var activeTab: BrowserTab?
    @Published var extensions: [InstalledExtension] = []
    @Published var sidePanel: SidePanelState?
    @Published var popup: ActionPopup?
    @Published var message: String?

    static let homeURL = URL(string: "https://www.google.com/")!

    override init() {
        super.init()
        controller.delegate = self
        window.model = self
        controller.didOpenWindow(window)
        newTab(url: Self.homeURL)
        controller.didFocusWindow(window)
        Task { await loadInstalledExtensions() }
    }

    // MARK: Tabs

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.webExtensionController = controller
        return configuration
    }

    @discardableResult
    func newTab(url: URL) -> BrowserTab {
        let tab = BrowserTab(model: self, configuration: makeConfiguration())
        tabs.append(tab)
        controller.didOpenTab(tab)
        activate(tab)
        tab.load(url)
        return tab
    }

    func activate(_ tab: BrowserTab) {
        guard activeTab !== tab else { return }
        let previous = activeTab
        activeTab = tab
        controller.didActivateTab(tab, previousActiveTab: previous)
        controller.didSelectTabs([tab])
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(of: tab) else { return }
        tabs.remove(at: index)
        controller.didCloseTab(tab, windowIsClosing: false)
        if activeTab === tab {
            if tabs.isEmpty {
                activeTab = nil
                newTab(url: Self.homeURL)
            } else {
                activate(tabs[min(index, tabs.count - 1)])
            }
        }
    }

    /// Address bar input: URL, host, or search words.
    func open(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let url: URL?
        if let u = URL(string: text), u.scheme != nil, u.host != nil {
            url = u
        } else if text.contains("."), !text.contains(" "), let u = URL(string: "https://" + text) {
            url = u
        } else {
            var comps = URLComponents(string: "https://www.google.com/search")!
            comps.queryItems = [URLQueryItem(name: "q", value: text)]
            url = comps.url
        }
        guard let url else { return }
        if let tab = activeTab { tab.load(url) } else { newTab(url: url) }
    }

    // MARK: Extensions

    func loadInstalledExtensions() async {
        let dir = ExtensionInstaller.extensionsDirectory
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for id in ids.sorted() {
            await loadExtension(id: id, at: dir.appendingPathComponent(id, isDirectory: true))
        }
    }

    func loadExtension(id: String, at dir: URL) async {
        do {
            let webExtension = try await WKWebExtension(resourceBaseURL: dir)
            let context = WKWebExtensionContext(for: webExtension)
            context.uniqueIdentifier = id  // stable storage across launches
            context.isInspectable = true
            // This prototype grants what the extension asks for (like
            // accepting Chrome's install dialog).
            for permission in webExtension.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in webExtension.allRequestedMatchPatterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            try controller.load(context)
            // Start the background worker now (event listeners such as
            // runtime.onMessage live there) and surface any startup error.
            if webExtension.hasBackgroundContent {
                context.loadBackgroundContent { [weak self] error in
                    let text = "background \(id): " + (error.map { "ERROR \($0)" } ?? "started")
                    NSLog("EXTENSION: %@", text)
                    if AutoTest.isEnabled { AutoTest.log(text) }
                    if let error { self?.message = "\(webExtension.displayName ?? id) のバックグラウンド処理を開始できません: \(error.localizedDescription)" }
                }
            } else if AutoTest.isEnabled {
                AutoTest.log("background \(id): none declared")
            }
            let installed = InstalledExtension(
                id: id, context: context,
                sidePanelPath: ExtensionInstaller.sidePanelPath(manifest: webExtension.manifest))
            extensions.removeAll { $0.id == id }
            extensions.append(installed)
            if !webExtension.errors.isEmpty {
                message = "\(installed.name): " + webExtension.errors.map { $0.localizedDescription }.joined(separator: "\n")
            }
        } catch {
            message = "拡張機能 \(id) を読み込めません: \(error.localizedDescription)"
        }
    }

    func install(fromStore input: String) async {
        guard let id = ExtensionInstaller.extensionID(from: input) else {
            message = "拡張機能のID（32文字）またはウェブストアのURLを入力してください"
            return
        }
        do {
            message = "ダウンロード中…"
            let data = try await ExtensionInstaller.download(storeID: id)
            try await install(package: data, id: id)
        } catch {
            message = "インストールに失敗しました: \(error.localizedDescription)"
        }
    }

    func install(fromFile url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let id = ExtensionInstaller.extensionID(from: url.lastPathComponent)
                ?? url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ", with: "_")
            try await install(package: data, id: id)
        } catch {
            message = "インストールに失敗しました: \(error.localizedDescription)"
        }
    }

    private func install(package data: Data, id: String) async throws {
        if let old = extensions.first(where: { $0.id == id }) {
            try? controller.unload(old.context)
            extensions.removeAll { $0.id == id }
        }
        let dir = try ExtensionInstaller.install(package: data, id: id)
        await loadExtension(id: id, at: dir)
        if let ext = extensions.first(where: { $0.id == id }) {
            message = "「\(ext.name)」をインストールしました"
        }
    }

    func uninstall(_ ext: InstalledExtension) {
        try? controller.unload(ext.context)
        extensions.removeAll { $0.id == ext.id }
        if sidePanel?.extensionID == ext.id { sidePanel = nil }
        try? FileManager.default.removeItem(at: ExtensionInstaller.extensionsDirectory.appendingPathComponent(ext.id))
    }

    /// Toolbar button: side-panel extensions toggle their panel
    /// (openPanelOnActionClick), others run their action / popup.
    func actionTapped(_ ext: InstalledExtension) {
        if ext.sidePanelPath != nil {
            if sidePanel?.extensionID == ext.id { sidePanel = nil } else { showSidePanel(ext) }
        } else {
            ext.context.performAction(for: activeTab)
        }
    }

    func showSidePanel(_ ext: InstalledExtension, path: String? = nil) {
        guard let panelPath = path ?? ext.sidePanelPath,
              let configuration = ext.context.webViewConfiguration else {
            message = "\(ext.name) にはサイドパネルがありません"
            return
        }
        let url = ext.context.baseURL.appendingPathComponent(panelPath.hasPrefix("/") ? String(panelPath.dropFirst()) : panelPath)
        if let current = sidePanel, current.extensionID == ext.id, current.url == url { return }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = true
        webView.load(URLRequest(url: url))
        sidePanel = SidePanelState(extensionID: ext.id, url: url, webView: webView)
    }

    func extensionFor(_ context: WKWebExtensionContext) -> InstalledExtension? {
        extensions.first { $0.context === context }
    }

    // MARK: WKWebExtensionControllerDelegate

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        let tab = newTab(url: configuration.url ?? Self.homeURL)
        completionHandler(tab, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        popup = ActionPopup(action: action)
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        completionHandler(permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        completionHandler(matchPatterns, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        completionHandler(urls, nil)
    }

    /// Messages from the chrome.sidePanel shim (runtime.sendNativeMessage).
    func webExtensionController(_ controller: WKWebExtensionController,
                                sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?,
                                for extensionContext: WKWebExtensionContext,
                                replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        defer { replyHandler(nil, nil) }
        guard let body = message as? [String: Any], let type = body["type"] as? String,
              let ext = extensionFor(extensionContext) else { return }
        switch type {
        case "sidePanel.open":
            showSidePanel(ext)
        case "sidePanel.close":
            if sidePanel?.extensionID == ext.id { sidePanel = nil }
        case "sidePanel.setOptions":
            if let options = body["options"] as? [String: Any] {
                if options["enabled"] as? Bool == false, sidePanel?.extensionID == ext.id {
                    sidePanel = nil
                } else if let path = options["path"] as? String, sidePanel?.extensionID == ext.id {
                    showSidePanel(ext, path: path)
                }
            }
        case "log":
            let text = "[\(ext.id.prefix(12))] \(body["message"] as? String ?? "")"
            NSLog("EXTENSION: %@", text)
            if AutoTest.isEnabled { AutoTest.log(text) }
        default:
            break
        }
    }
}
