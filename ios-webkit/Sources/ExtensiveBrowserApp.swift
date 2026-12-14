import SwiftUI

@main
struct ExtensiveBrowserApp: App {
    @StateObject private var model = BrowserModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .task {
                    if AutoTest.isEnabled { await AutoTest.run(model: model) }
                }
        }
    }
}
