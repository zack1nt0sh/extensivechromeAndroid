import Foundation

/// Downloads / unpacks Chrome extensions and adapts them for WebKit:
/// WebKit has no chrome.sidePanel, so a small shim is added to the
/// background worker and every extension page. The shim forwards
/// sidePanel.open()/close()/setOptions() to the app (native messaging),
/// which shows the panel itself.
enum ExtensionInstaller {
    static var extensionsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Extensions", isDirectory: true)
    }

    /// Accepts a Chrome Web Store URL or a bare 32-letter extension ID.
    static func extensionID(from input: String) -> String? {
        let pattern = "[a-p]{32}"
        guard let range = input.range(of: pattern, options: .regularExpression) else { return nil }
        return String(input[range])
    }

    static func download(storeID id: String) async throws -> Data {
        var comps = URLComponents(string: "https://clients2.google.com/service/update2/crx")!
        comps.queryItems = [
            URLQueryItem(name: "response", value: "redirect"),
            URLQueryItem(name: "prodversion", value: "160.0.0.0"),
            URLQueryItem(name: "acceptformat", value: "crx2,crx3"),
            URLQueryItem(name: "x", value: "id=\(id)&uc"),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 || data.isEmpty {
            throw NSError(domain: "ExtensionInstaller", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "ウェブストアからのダウンロードに失敗しました (HTTP \(http.statusCode))"])
        }
        return data
    }

    /// Unpacks a .crx or .zip into Extensions/<id>/ and patches it. Returns the directory.
    static func install(package data: Data, id: String) throws -> URL {
        let fm = FileManager.default
        let dir = extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try ZipArchive.extract(ZipArchive.zipPayload(ofCRX: data), to: dir)
        try patch(extensionAt: dir)
        return dir
    }

    static let shimFile = "__extensive_shim.js"
    static let shimMarker = "Added by ExtensiveBrowser: chrome.sidePanel for WebKit."

    static func patch(extensionAt dir: URL) throws {
        let manifestURL = dir.appendingPathComponent("manifest.json")
        let raw = try Data(contentsOf: manifestURL)
        guard var manifest = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw NSError(domain: "ExtensionInstaller", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "manifest.json を読めません"])
        }
        try shimSource.write(to: dir.appendingPathComponent(shimFile), atomically: true, encoding: .utf8)

        // Background: iOS only runs service workers in WKWebView for apps with
        // Apple's browser entitlement, so an MV3 "service_worker" never starts.
        // Run the same script as a non-persistent background page instead
        // (supported by WebKit for MV3), and turn importScripts('a.js', ...)
        // with literal paths into additional background scripts.
        if var background = manifest["background"] as? [String: Any] {
            var scripts = background["scripts"] as? [String] ?? []
            if let worker = background["service_worker"] as? String {
                let workerURL = dir.appendingPathComponent(worker.hasPrefix("/") ? String(worker.dropFirst()) : worker)
                let source = (try? String(contentsOf: workerURL, encoding: .utf8)) ?? ""
                scripts += importedScripts(in: source, relativeTo: worker)
                scripts.append(worker)
                background.removeValue(forKey: "service_worker")
                background["scripts"] = scripts
                background["persistent"] = false
                manifest["background"] = background
            }
            // Prepend the shim (and an importScripts no-op for converted workers)
            // to the first background script.
            if let first = scripts.first {
                let file = dir.appendingPathComponent(first.hasPrefix("/") ? String(first.dropFirst()) : first)
                if var source = try? String(contentsOf: file, encoding: .utf8), !source.contains(shimMarker) {
                    source = shimSource + "\n" + importScriptsShim + "\n" + source
                    try source.write(to: file, atomically: true, encoding: .utf8)
                }
            }
        }

        // Native messaging lets the shim reach the app.
        var permissions = manifest["permissions"] as? [String] ?? []
        if !permissions.contains("nativeMessaging") { permissions.append("nativeMessaging") }
        manifest["permissions"] = permissions

        let out = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
        try out.write(to: manifestURL)

        // Every extension page gets the shim as its first script.
        let tag = "<script src=\"/\(shimFile)\"></script>"
        if let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let file as URL in walker where file.pathExtension.lowercased() == "html" {
                guard var html = try? String(contentsOf: file, encoding: .utf8), !html.contains(shimFile) else { continue }
                if let head = html.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                    html.insert(contentsOf: tag, at: head.upperBound)
                } else {
                    html = tag + html
                }
                try html.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Literal paths passed to importScripts(...) in a service worker script.
    static func importedScripts(in source: String, relativeTo worker: String) -> [String] {
        guard let call = try? NSRegularExpression(pattern: #"importScripts\s*\(([^)]*)\)"#),
              let literal = try? NSRegularExpression(pattern: #"['"]([^'"]+)['"]"#) else { return [] }
        let base = (worker as NSString).deletingLastPathComponent
        var result: [String] = []
        let ns = source as NSString
        for match in call.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let args = ns.substring(with: match.range(at: 1)) as NSString
            for lit in literal.matches(in: args as String, range: NSRange(location: 0, length: args.length)) {
                var path = args.substring(with: lit.range(at: 1))
                if path.hasPrefix("/") { path.removeFirst() } else if !base.isEmpty { path = base + "/" + path }
                if !result.contains(path) { result.append(path) }
            }
        }
        return result
    }

    /// In a background page the converted worker's importScripts() calls must
    /// not fail; the scripts are already listed in background.scripts.
    static let importScriptsShim = "if (typeof importScripts !== 'function') { globalThis.importScripts = () => {}; }"

    /// Name and a readable list of what the extension asks for (install dialog).
    static func permissionSummary(extensionAt dir: URL) -> (name: String, summary: String) {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("（不明）", "manifest.json を読めません")
        }
        var name = manifest["name"] as? String ?? "（名前なし）"
        if name.hasPrefix("__MSG_"), name.hasSuffix("__") {
            let key = String(name.dropFirst(6).dropLast(2)).lowercased()
            for locale in ["ja", manifest["default_locale"] as? String ?? "en", "en"] {
                if let d = try? Data(contentsOf: dir.appendingPathComponent("_locales/\(locale)/messages.json")),
                   let messages = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let entry = messages.first(where: { $0.key.lowercased() == key })?.value as? [String: Any],
                   let text = entry["message"] as? String {
                    name = text
                    break
                }
            }
        }
        let permissions = (manifest["permissions"] as? [String] ?? []).filter { $0 != "nativeMessaging" }
        var hosts = manifest["host_permissions"] as? [String] ?? []
        for script in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            hosts += script["matches"] as? [String] ?? []
        }
        let allSites = hosts.contains { $0 == "<all_urls>" || $0.hasPrefix("*://*/") || $0.hasPrefix("http://*/") || $0.hasPrefix("https://*/") }
        var lines: [String] = []
        if allSites { lines.append("・すべてのウェブサイトのデータの読み取りと変更") }
        else if !hosts.isEmpty { lines.append("・次のサイトのデータの読み取りと変更: " + Array(Set(hosts)).sorted().prefix(5).joined(separator: ", ")) }
        if !permissions.isEmpty { lines.append("・権限: " + permissions.joined(separator: ", ")) }
        if permissions.contains("debugger") { lines.append("※ debugger はこのブラウザでは使えないため、一部の機能が動かない可能性があります") }
        return (name, lines.isEmpty ? "特別な権限は要求していません" : lines.joined(separator: "\n"))
    }

    /// Side panel page declared by the extension (manifest "side_panel.default_path").
    static func sidePanelPath(manifest: [String: Any]) -> String? {
        (manifest["side_panel"] as? [String: Any])?["default_path"] as? String
    }

    static let shimSource = #"""
    // Added by ExtensiveBrowser: chrome.sidePanel for WebKit.
    (() => {
      const api = (typeof browser !== 'undefined') ? browser : (typeof chrome !== 'undefined' ? chrome : null);
      if (!api || !api.runtime) return;
      const send = (msg) => {
        try { return Promise.resolve(api.runtime.sendNativeMessage('extensive', msg)).catch(() => undefined); }
        catch (e) { return Promise.resolve(); }
      };
      const listeners = () => {
        const set = new Set();
        return { addListener: (f) => set.add(f), removeListener: (f) => set.delete(f), hasListener: (f) => set.has(f) };
      };
      let behavior = { openPanelOnActionClick: true };
      const sidePanel = {
        setPanelBehavior: async (b) => { behavior = Object.assign({}, behavior, b || {}); await send({ type: 'sidePanel.setPanelBehavior', behavior }); },
        getPanelBehavior: async () => behavior,
        setOptions: async (o) => { await send({ type: 'sidePanel.setOptions', options: o || {} }); },
        getOptions: async () => ({ enabled: true }),
        open: async (o) => { await send({ type: 'sidePanel.open', options: o || {} }); },
        close: async (o) => { await send({ type: 'sidePanel.close', options: o || {} }); },
        getLayout: async () => ({ side: 'right' }),
        onOpened: listeners(),
        onClosed: listeners(),
      };
      const define = (ns, name, value) => {
        if (!ns || ns[name] || !value) return;
        try { ns[name] = value; } catch (e) {}
        if (!ns[name]) { try { Object.defineProperty(ns, name, { value, configurable: true }); } catch (e) {} }
      };
      for (const ns of [globalThis.chrome, globalThis.browser]) {
        define(ns, 'sidePanel', sidePanel);
        // WebKit names Chrome's contextMenus API "menus".
        define(ns, 'contextMenus', ns && ns.menus);
      }
      if (typeof globalThis.chrome === 'undefined') { try { globalThis.chrome = api; } catch (e) {} }
      // Report where the shim runs and any uncaught errors to the app log.
      const where = (typeof document === 'undefined') ? 'worker' : (location.pathname || 'page');
      send({ type: 'log', message: 'shim loaded: ' + where + ' contextMenus=' + typeof (globalThis.chrome && globalThis.chrome.contextMenus) });
      try {
        globalThis.addEventListener('error', (e) => send({ type: 'log', message: where + ' error: ' + (e.message || e) + ' @' + (e.filename || '') + ':' + (e.lineno || '') }));
        globalThis.addEventListener('unhandledrejection', (e) => send({ type: 'log', message: where + ' unhandled rejection: ' + (e.reason && (e.reason.stack || e.reason)) }));
      } catch (e) {}
    })();
    """#
}
