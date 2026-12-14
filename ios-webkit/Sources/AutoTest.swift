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
                // The probe extension has a "read this page" button (tabs + scripting).
                if let webView = model.sidePanel?.webView {
                    _ = try? await webView.evaluateJavaScript(
                        "(() => { const b = document.getElementById('read'); if (b) b.click(); return !!b; })()")
                    try? await Task.sleep(for: .seconds(5))
                    result["panelAfterRead"] = await probe(webView)
                    await checkpoint("panel-read-\(ext.id.prefix(8))")
                }
            }
            results.append(result)
        }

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
