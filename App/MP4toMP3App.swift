import SwiftUI

@main
struct MP4toMP3App: App {
    @StateObject private var model = ConverterModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 680, minHeight: 580)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Video…") {
                    model.openPanel()
                }
                .keyboardShortcut("o")
            }
        }
    }
}
