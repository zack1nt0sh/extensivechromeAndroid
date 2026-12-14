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

/// An extension waiting for the user's OK before it is added.
struct PendingInstall: Identifiable {
    let id: String
    let name: String
    let summary: String
    let continuation: CheckedContinuation<Bool, Never>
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
    @Published var pendingInstall: PendingInstall?

    /// The page AI assistant shipped inside the app (extensions/page-assistant).
    static let builtInAssistantID = "builtin-page-assistant"

    /// Gemini app (gemini.google.com) as a native side panel: the user's own
    /// Google account and Gemini quota, no API key. Opened as a top-level page
    /// so sign-in cookies work (an iframe would be blocked by WebKit's
    /// tracking prevention).
    static let geminiPanelID = "gemini"
    static let geminiURL = URL(string: "https://gemini.google.com/app")!
    private var geminiWebView: WKWebView?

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
        // Same UA suffix as Safari: some sign-in pages (e.g. Google) refuse
        // web views whose user agent lacks it.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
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
        installBuiltInAssistant()
        let dir = ExtensionInstaller.extensionsDirectory
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for id in ids.sorted() where !id.hasPrefix(".") {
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

    /// Copies the bundled assistant into place on every launch so it is
    /// updated together with the app (its settings live in extension storage).
    func installBuiltInAssistant() {
        guard let source = Bundle.main.url(forResource: "page-assistant", withExtension: nil) else {
            message = "内蔵AIアシスタントが見つかりません"
            return
        }
        let fm = FileManager.default
        let target = ExtensionInstaller.extensionsDirectory.appendingPathComponent(Self.builtInAssistantID, isDirectory: true)
        do {
            try fm.createDirectory(at: ExtensionInstaller.extensionsDirectory, withIntermediateDirectories: true)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
            try ExtensionInstaller.patch(extensionAt: target)
        } catch {
            message = "内蔵AIアシスタントを準備できません: \(error.localizedDescription)"
        }
    }

    /// Asks the user before an extension is added, listing what it can access.
    private func confirmInstall(id: String, at dir: URL) async -> Bool {
        let info = ExtensionInstaller.permissionSummary(extensionAt: dir)
        return await confirm(title: "「\(info.name)」を追加しますか？", summary: info.summary)
    }

    /// Yes/no question to the user (auto-accepted only in the simulator autotest).
    func confirm(title: String, summary: String) async -> Bool {
        if AutoTest.isEnabled { return true }
        if pendingInstall != nil { resolvePendingInstall(false) }
        return await withCheckedContinuation { continuation in
            pendingInstall = PendingInstall(id: UUID().uuidString, name: title, summary: summary, continuation: continuation)
        }
    }

    func resolvePendingInstall(_ accepted: Bool) {
        guard let pending = pendingInstall else { return }
        pendingInstall = nil
        pending.continuation.resume(returning: accepted)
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
        guard id != Self.builtInAssistantID else { throw NSError(domain: "ExtensiveBrowser", code: 2) }
        // Unpack to a staging directory first: nothing replaces an installed
        // extension until the user agrees.
        let staging = ExtensionInstaller.extensionsDirectory.appendingPathComponent(".staging-\(id)", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        _ = try ExtensionInstaller.install(package: data, id: ".staging-\(id)")
        guard await confirmInstall(id: id, at: staging) else {
            try? FileManager.default.removeItem(at: staging)
            message = "インストールをキャンセルしました"
            return
        }
        if let old = extensions.first(where: { $0.id == id }) {
            try? controller.unload(old.context)
            extensions.removeAll { $0.id == id }
        }
        let dir = ExtensionInstaller.extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.moveItem(at: staging, to: dir)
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
        // The built-in assistant opens Gemini itself (Google account, no API key).
        if ext.id == Self.builtInAssistantID {
            if sidePanel?.extensionID == Self.geminiPanelID { sidePanel = nil } else { showGeminiPanel() }
            return
        }
        if ext.sidePanelPath != nil {
            if sidePanel?.extensionID == ext.id { sidePanel = nil } else { showSidePanel(ext) }
        } else {
            ext.context.performAction(for: activeTab)
        }
    }

    func showGeminiPanel() {
        let webView: WKWebView
        if let existing = geminiWebView {
            webView = existing
        } else {
            webView = WKWebView(frame: .zero, configuration: makeConfiguration())
            webView.isInspectable = true
            webView.allowsBackForwardNavigationGestures = true
            webView.load(URLRequest(url: Self.geminiURL))
            geminiWebView = webView
        }
        sidePanel = SidePanelState(extensionID: Self.geminiPanelID, url: Self.geminiURL, webView: webView)
    }

    /// Puts the current page (and an instruction) into Gemini's prompt box,
    /// sending it when `send` is true. Returns a short status for the UI/tests.
    @discardableResult
    func sendPageToGemini(instruction: String, send: Bool) async -> String {
        guard let tab = activeTab else { return "no-tab" }
        if sidePanel?.extensionID != Self.geminiPanelID {
            showGeminiPanel()
            try? await Task.sleep(for: .seconds(3))
        }
        guard let gemini = geminiWebView else { return "no-gemini" }
        let pageJS = """
        JSON.stringify({ title: document.title, url: location.href,
          text: (document.body ? document.body.innerText : '').slice(0, 30000),
          truncated: (document.body ? document.body.innerText.length : 0) > 30000 })
        """
        guard let json = try? await tab.webView.evaluateJavaScript(pageJS) as? String,
              let page = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            message = "このページの内容を読み取れません"
            return "page-unreadable"
        }
        let title = page["title"] as? String ?? ""
        let url = page["url"] as? String ?? ""
        let body = page["text"] as? String ?? ""
        let truncated = (page["truncated"] as? Bool ?? false) ? "\n（長いページのため先頭部分のみ）" : ""
        let prompt = (instruction.isEmpty ? "次のWebページについて質問します。" : instruction)
            + "\n\n<page>\nタイトル: \(title)\nURL: \(url)\(truncated)\n本文:\n\(body)\n</page>"
        let insertJS = """
        const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
        const findEditor = () => document.querySelector('rich-textarea .ql-editor[contenteditable="true"], div.ql-editor[contenteditable="true"], [contenteditable="true"][role="textbox"], textarea[aria-label]');
        const findSend = () => document.querySelector('button.send-button, button[data-test-id="send-button"], button[aria-label*="送信"], button[aria-label*="Send"]');
        let editor = null;
        for (let i = 0; i < 40 && !(editor = findEditor()); i++) await sleep(250);
        if (!editor) return 'editor-not-found';
        editor.focus();
        if (editor.tagName === 'TEXTAREA') { editor.value = text; editor.dispatchEvent(new Event('input', { bubbles: true })); }
        else { document.execCommand('selectAll', false); document.execCommand('insertText', false, text); }
        if (!send) return 'inserted';
        for (let i = 0; i < 24; i++) {
          const b = findSend();
          if (b && !b.disabled && b.getAttribute('aria-disabled') !== 'true') { b.click(); return 'sent'; }
          await sleep(250);
        }
        return 'inserted-not-sent';
        """
        let result: String
        do {
            result = (try await gemini.callAsyncJavaScript(
                insertJS, arguments: ["text": prompt, "send": send], contentWorld: .page) as? String) ?? "unknown"
        } catch {
            result = "error: \(error.localizedDescription)"
        }
        if result == "editor-not-found" || result.hasPrefix("error") {
            UIPasteboard.general.string = prompt
            message = "Gemini の入力欄が見つかりません（ログインが必要かもしれません）。内容をコピーしたので、入力欄に貼り付けてください。"
        } else if result == "inserted-not-sent", send {
            message = "入力欄に入れました。Gemini の送信ボタンを押してください。"
        }
        return result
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
        let requested = permissions
        let name = extensionFor(extensionContext)?.name ?? "拡張機能"
        let list = requested.map { "\($0)" }.sorted().prefix(8).joined(separator: "\n")
        Task {
            let ok = await self.confirm(title: "「\(name)」が追加の許可を求めています", summary: list)
            completionHandler(ok ? requested : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        let requested = matchPatterns
        let name = extensionFor(extensionContext)?.name ?? "拡張機能"
        let list = requested.map { "\($0)" }.sorted().prefix(8).joined(separator: "\n")
        Task {
            let ok = await self.confirm(title: "「\(name)」が追加の許可を求めています", summary: list)
            completionHandler(ok ? requested : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let requested = urls
        let name = extensionFor(extensionContext)?.name ?? "拡張機能"
        let list = requested.map { "\($0)" }.sorted().prefix(8).joined(separator: "\n")
        Task {
            let ok = await self.confirm(title: "「\(name)」が追加の許可を求めています", summary: list)
            completionHandler(ok ? requested : [], nil)
        }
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
