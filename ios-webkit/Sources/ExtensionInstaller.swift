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

        // Background worker: prepend the shim to the worker script itself
        // (works whether WebKit runs it as a worker, a module or a page).
        if let background = manifest["background"] as? [String: Any] {
            var scripts: [String] = []
            if let worker = background["service_worker"] as? String { scripts.append(worker) }
            scripts += background["scripts"] as? [String] ?? []
            for script in scripts {
                let file = dir.appendingPathComponent(script.hasPrefix("/") ? String(script.dropFirst()) : script)
                guard var source = try? String(contentsOf: file, encoding: .utf8),
                      !source.contains(shimMarker) else { continue }
                source = shimSource + "\n" + source
                try source.write(to: file, atomically: true, encoding: .utf8)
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
