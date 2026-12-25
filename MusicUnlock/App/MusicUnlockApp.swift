import SwiftUI

@main
struct MusicUnlockApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(app)
                .onOpenURL { url in
                    app.addFiles(urls: [url])
                }
        }
    }
}
