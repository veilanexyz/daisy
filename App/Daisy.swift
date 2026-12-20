import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct Daisy: App {
    @StateObject private var journal = Journal()
    var body: some Scene {
        #if os(macOS)
        Window("daisy", id: "main") {
            AppView(compact: false).environmentObject(journal)
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in
                    journal.flush()
                }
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
