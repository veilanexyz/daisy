import SwiftUI

@main
struct Daisy: App {
    @StateObject private var journal = Journal()
    var body: some Scene {
        #if os(macOS)
        Window("daisy", id: "main") {
            AppView(compact: false).environmentObject(journal)
                .frame(minWidth: 880, minHeight: 620)
        }
        .defaultSize(width: 1050, height: 820)
        .windowStyle(.hiddenTitleBar)
        #else
        WindowGroup {
            AppView(compact: true).environmentObject(journal)
        }
        #endif
    }
}
