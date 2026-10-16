import SwiftUI

@main
struct ClonyApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Clony", id: MainWindow.id) {
            MainWindow()
                .environmentObject(model)
        }
        // Al primo avvio la finestra si apre da sola; poi Clony parte solo nella barra dei menu.
        .defaultLaunchBehavior(model.pairs.isEmpty ? .presented : .suppressed)
        .defaultSize(width: 900, height: 600)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuova coppia di cartelle…") { model.isAddingPair = true }
                    .keyboardShortcut("n")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Impostazioni…") { model.selection = .settings }
                    .keyboardShortcut(",")
            }
            CommandMenu("Sincronizzazione") {
                Button("Sincronizza tutto") { model.syncAll() }
                    .keyboardShortcut("r")
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            Image(systemName: model.needsAttention
                  ? "exclamationmark.arrow.triangle.2.circlepath"
                  : model.isSyncingAny ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.triangle.2.circlepath")
        }
        .menuBarExtraStyle(.window)
    }
}
