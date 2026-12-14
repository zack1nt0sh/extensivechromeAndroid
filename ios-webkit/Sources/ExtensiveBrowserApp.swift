import SwiftUI

@main
struct ExtensiveBrowserApp: App {
    @StateObject private var model = BrowserModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
    }
}
