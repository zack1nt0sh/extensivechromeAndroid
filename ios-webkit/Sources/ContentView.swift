import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @EnvironmentObject var model: BrowserModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var address = ""
    @State private var showStoreInstall = false
    @State private var storeInput = ""
    @State private var showFileImporter = false
    @State private var panelWidth: CGFloat = 400

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            tabStrip
            Divider()
            GeometryReader { geo in
                HStack(spacing: 0) {
                    if let tab = model.activeTab {
                        WebViewHost(webView: tab.webView)
                    } else {
                        Color(.systemBackground)
                    }
                    if let panel = model.sidePanel, sizeClass == .regular {
                        Divider()
                        sidePanelView(panel)
                            .frame(width: min(panelWidth, geo.size.width * 0.6))
                    }
                }
            }
        }
        // Narrow windows (iPhone, Slide Over): show the panel as a full sheet.
        .sheet(isPresented: Binding(
            get: { model.sidePanel != nil && sizeClass != .regular },
            set: { if !$0 { model.sidePanel = nil } })) {
            if let panel = model.sidePanel { sidePanelView(panel) }
        }
        .sheet(item: $model.popup, onDismiss: nil) { popup in
            PopupHost(action: popup.action)
                .onDisappear { popup.action.closePopup() }
        }
        .alert("ウェブストアから追加", isPresented: $showStoreInstall) {
            TextField("ウェブストアのURL または 拡張機能ID", text: $storeInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("追加") { let input = storeInput; Task { await model.install(fromStore: input) } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("chromewebstore.google.com の拡張機能ページのURLを貼り付けてください")
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.zip, UTType(filenameExtension: "crx") ?? .data, .data]) { result in
            if case .success(let url) = result { Task { await model.install(fromFile: url) } }
        }
        .alert(model.pendingInstall?.name ?? "",
               isPresented: Binding(get: { model.pendingInstall != nil }, set: { _ in })) {
            Button("許可する") { model.resolvePendingInstall(true) }
            Button("キャンセル", role: .cancel) { model.resolvePendingInstall(false) }
        } message: {
            Text(model.pendingInstall?.summary ?? "")
        }
        .alert("お知らせ", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
        .onChange(of: model.activeTab?.url) { _, url in address = url?.absoluteString ?? "" }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button { model.activeTab?.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!(model.activeTab?.canGoBack ?? false))
            Button { model.activeTab?.webView.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!(model.activeTab?.canGoForward ?? false))
            Button { model.activeTab?.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
            TextField("検索またはURLを入力", text: $address)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { model.open(address) }
            ForEach(model.extensions) { ext in
                Button { model.actionTapped(ext) } label: {
                    if let icon = ext.icon {
                        Image(uiImage: icon).resizable().frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "puzzlepiece.extension")
                    }
                }
                .contextMenu {
                    Text(ext.name)
                    if ext.id == BrowserModel.builtInAssistantID {
                        Button("Gemini（Googleアカウント）を開く") { model.showGeminiPanel() }
                        Button("APIキー方式のパネルを開く") { model.showSidePanel(ext) }
                    } else if ext.sidePanelPath != nil {
                        Button("サイドパネルを開く") { model.showSidePanel(ext) }
                    }
                    Button("アクションを実行") { ext.context.performAction(for: model.activeTab) }
                    if ext.id != BrowserModel.builtInAssistantID {
                        Button("削除", role: .destructive) { model.uninstall(ext) }
                    }
                }
            }
            Menu {
                Button("ウェブストアから追加…") { storeInput = ""; showStoreInstall = true }
                Button("ファイル（.crx / .zip）から追加…") { showFileImporter = true }
            } label: {
                Image(systemName: "puzzlepiece.extension.fill")
            }
            Button { model.newTab(url: BrowserModel.homeURL) } label: { Image(systemName: "plus.square.on.square") }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.tabs, id: \.self) { tab in
                    TabChip(tab: tab, isActive: tab === model.activeTab,
                            select: { model.activate(tab) }, close: { model.close(tab) })
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private func sidePanelView(_ panel: SidePanelState) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(panel.extensionID == BrowserModel.geminiPanelID
                     ? "Gemini" : (model.extensions.first { $0.id == panel.extensionID }?.name ?? ""))
                    .font(.headline).lineLimit(1)
                Spacer()
                Button { model.sidePanel = nil } label: { Image(systemName: "xmark") }
            }
            .padding(10)
            if panel.extensionID == BrowserModel.geminiPanelID {
                // Same idea as "Gemini in Chrome": hand the current page to Gemini.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        geminiButton("要約", "このページの内容を日本語で簡潔に要約してください。重要なポイントを箇条書きで。")
                        geminiButton("要点3つ", "このページの重要なポイントを3つ挙げて、それぞれ一文で説明してください。")
                        geminiButton("関連する質問", "このページを読んだ人が次に知りたくなりそうな質問を5つ挙げてください。")
                        Button("ページを添付") { Task { await model.sendPageToGemini(instruction: "", send: false) } }
                            .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.bottom, 6)
            }
            Divider()
            WebViewHost(webView: panel.webView)
        }
    }
}

extension ContentView {
    fileprivate func geminiButton(_ title: String, _ instruction: String) -> some View {
        Button(title) { Task { await model.sendPageToGemini(instruction: instruction, send: true) } }
            .buttonStyle(.bordered)
    }
}

private struct TabChip: View {
    @ObservedObject var tab: BrowserTab
    let isActive: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(tab.title.isEmpty ? (tab.url?.host ?? "新しいタブ") : tab.title)
                .lineLimit(1)
                .frame(maxWidth: 180)
            Button(action: close) { Image(systemName: "xmark").font(.caption) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isActive ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture(perform: select)
    }
}

/// Hosts an existing WKWebView (tabs and panels own their web views).
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        attach(webView, to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if webView.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            attach(webView, to: container)
        }
    }

    private func attach(_ webView: WKWebView, to container: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}

/// Shows an extension action popup.
struct PopupHost: UIViewControllerRepresentable {
    let action: WKWebExtension.Action

    func makeUIViewController(context: Context) -> UIViewController {
        if let vc = action.popupViewController { return vc }
        let vc = UIViewController()
        if let webView = action.popupWebView {
            vc.view = webView
        }
        return vc
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
