import SwiftUI

@main
struct LingIOSApp: App {
    @StateObject private var store: MemoStore
    @StateObject private var transcriber: TranscriptionCoordinator

    init() {
        let store = MemoStore()
        _store = StateObject(wrappedValue: store)
        _transcriber = StateObject(wrappedValue: TranscriptionCoordinator(store: store))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(transcriber)
                .preferredColorScheme(.light)
        }
    }
}
