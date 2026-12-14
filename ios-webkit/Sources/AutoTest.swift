import Foundation
import WebKit

/// Automated smoke test, only when launched with `-autotest` (used by the
/// test-ios-webkit workflow on the iPad Simulator). Installs packages from
/// Documents/autotest/packages and store IDs given as `-autotestStore <id>`,
/// opens each side panel, records what the panel shows, and writes
/// phase-*.txt markers so the workflow can take screenshots.
@MainActor
enum AutoTest {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-autotest") }
    static var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("autotest", isDirectory: true)
    }
    private static var phase = 0

    static func log(_ text: String) {
        NSLog("AUTOTEST: %@", text)
        let line = "\(Date()) \(text)\n"
        let file = dir.appendingPathComponent("log.txt")
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// Lets the workflow take a screenshot of the current state.
    static func checkpoint(_ label: String) async {
        phase += 1
        let name = String(format: "phase-%02d-%@.txt", phase, label)
        try? label.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        log("checkpoint \(name)")
        try? await Task.sleep(for: .seconds(6))
    }

    static func run(model: BrowserModel) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("start")
        try? await Task.sleep(for: .seconds(3))
        model.open("https://example.com/")
        try? await Task.sleep(for: .seconds(5))
        await checkpoint("launched")

        let packages = (try? FileManager.default.contentsOfDirectory(
            at: dir.appendingPathComponent("packages"), includingPropertiesForKeys: nil)) ?? []
        for file in packages.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            await model.install(fromFile: file)
            log("install file \(file.lastPathComponent): \(model.message ?? "-")")
            model.message = nil
        }
        let args = ProcessInfo.processInfo.arguments
        for (i, arg) in args.enumerated() where arg == "-autotestStore" && i + 1 < args.count {
            await model.install(fromStore: args[i + 1])
            log("install store \(args[i + 1]): \(model.message ?? "-")")
            model.message = nil
        }
        await checkpoint("installed")

        var results: [[String: Any]] = []
        for ext in model.extensions {
            var result: [String: Any] = [
                "id": ext.id,
                "name": ext.name,
                "sidePanelPath": ext.sidePanelPath ?? "",
                "extensionErrors": ext.context.webExtension.errors.map { "\($0)" },
                "contextErrors": ext.context.errors.map { "\($0)" },
                "requestedPermissions": ext.context.webExtension.requestedPermissions.map { "\($0)" },
            ]
            if ext.sidePanelPath != nil {
                model.showSidePanel(ext)
                try? await Task.sleep(for: .seconds(10))
                result["panel"] = await probe(model.sidePanel?.webView)
                await checkpoint("panel-\(ext.id.prefix(8))")
                // Built-in assistant: optionally ask Gemini for real (key from a CI secret).
                if ext.id == BrowserModel.builtInAssistantID, let webView = model.sidePanel?.webView,
                   let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-autotestGeminiKey"),
                   i + 1 < ProcessInfo.processInfo.arguments.count {
                    let key = ProcessInfo.processInfo.arguments[i + 1]
                    _ = try? await webView.callAsyncJavaScript(
                        "await chrome.storage.local.set({ apiKey: key }); return true;",
                        arguments: ["key": key], contentWorld: .page)
                    webView.reload()
                    try? await Task.sleep(for: .seconds(4))
                    _ = try? await webView.evaluateJavaScript(
                        "(() => { const b = document.querySelector('#quick [data-prompt]'); if (b) b.click(); return !!b; })()")
                    try? await Task.sleep(for: .seconds(25))
                    result["geminiAnswer"] = await probe(webView)
                    await checkpoint("assistant-gemini")
                    _ = try? await webView.callAsyncJavaScript(
                        "await chrome.storage.local.remove('apiKey'); return true;", contentWorld: .page)
                }
                // The probe extension has a "read this page" button (tabs + scripting).
                if let webView = model.sidePanel?.webView {
                    _ = try? await webView.evaluateJavaScript(
                        "(() => { const b = document.getElementById('read'); if (b) b.click(); return !!b; })()")
                    try? await Task.sleep(for: .seconds(5))
                    result["panelAfterRead"] = await probe(webView)
                    result["apiChecks"] = await apiChecks(webView)
                    await checkpoint("panel-read-\(ext.id.prefix(8))")
                }
            }
            results.append(result)
        }

        // Native Gemini panel (Google account): load it and try to put the page
        // into its prompt box without sending (the runner is not signed in).
        model.showGeminiPanel()
        try? await Task.sleep(for: .seconds(12))
        await checkpoint("gemini-native")
        let geminiResult = await model.sendPageToGemini(instruction: "テスト（送信しません）", send: false)
        log("gemini native insert: \(geminiResult)")
        model.message = nil
        await checkpoint("gemini-native-inserted")
        let geminiURL = model.sidePanel?.webView.url?.absoluteString ?? ""
        results.append(["id": "gemini-native", "insert": geminiResult, "url": geminiURL])

        let summary: [String: Any] = [
            "tabs": model.tabs.map { $0.webView.url?.absoluteString ?? "" },
            "extensions": results,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("result.json"))
        }
        log("done")
        await checkpoint("done")
    }

    /// Calls the APIs side-chat extensions rely on, one by one, from the panel.
    static func apiChecks(_ webView: WKWebView) async -> Any {
        let js = """
        const out = {};
        const withTimeout = (p, ms) => Promise.race([p, new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), ms))]);
        let tabId = null;
        try {
          const tabs = await withTimeout(chrome.tabs.query({ active: true, currentWindow: true }), 4000);
          out.tabsQuery = tabs.map(t => ({ id: t.id, url: t.url, title: t.title }));
          tabId = tabs.length ? tabs[0].id : null;
        } catch (e) { out.tabsQueryError = String(e); }
        try {
          const r = await withTimeout(chrome.scripting.executeScript({ target: { tabId }, func: () => document.title }), 4000);
          out.executeScript = r.map(x => x.result);
        } catch (e) { out.executeScriptError = String(e); }
        try {
          const reply = await withTimeout(chrome.runtime.sendMessage({ type: 'page' }), 6000);
          out.sendMessageToBackground = (reply === undefined) ? 'resolved with no reply (no listener?)' : reply;
        } catch (e) { out.sendMessageError = String(e); }
        out.apis = { contextMenus: typeof chrome.contextMenus, menus: typeof chrome.menus, sidePanel: typeof chrome.sidePanel, scripting: typeof chrome.scripting };
        try { await withTimeout(chrome.storage.local.set({ probe: 1 }), 3000); out.storage = (await chrome.storage.local.get('probe')).probe; }
        catch (e) { out.storageError = String(e); }
        return out;
        """
        do {
            return try await webView.callAsyncJavaScript(js, contentWorld: .page) ?? "nil"
        } catch {
            return "callAsyncJavaScript error: \(error)"
        }
    }

    /// Snapshot of what an extension page shows (and which chrome APIs it sees).
    static func probe(_ webView: WKWebView?) async -> Any {
        guard let webView else { return "no side panel web view" }
        let js = """
        JSON.stringify({
          url: location.href,
          title: document.title,
          ok: Array.from(document.querySelectorAll('li.ok')).map(e => e.textContent),
          ng: Array.from(document.querySelectorAll('li.ng')).map(e => e.textContent),
          hasChrome: typeof chrome !== 'undefined',
          hasSidePanel: typeof chrome !== 'undefined' && !!chrome.sidePanel,
          text: (document.body ? document.body.innerText : '').slice(0, 1500)
        })
        """
        do {
            let value = try await webView.evaluateJavaScript(js)
            if let string = value as? String,
               let object = try? JSONSerialization.jsonObject(with: Data(string.utf8)) {
                return object
            }
            return "\(value ?? "nil")"
        } catch {
            return "evaluateJavaScript error: \(error)"
        }
    }
}
