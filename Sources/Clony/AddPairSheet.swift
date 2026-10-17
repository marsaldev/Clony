import ClonyCore
import SwiftUI

struct AddPairSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var folderA: URL?
    @State private var folderB: URL?
    @State private var name = ""

    private var validationError: String? {
        guard let folderA, let folderB else { return nil }
        do {
            try model.validateNewPair(folderA, folderB)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var onRemovableStorage: Bool {
        [folderA, folderB].compactMap { $0 }.contains { FolderLocation.volumeInfo(for: $0) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    FolderPickerRow(side: .a, url: $folderA)
                    FolderPickerRow(side: .b, url: $folderB)
                } header: {
                    Text("Nuova coppia di cartelle")
                } footer: {
                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    TextField("Nome", text: $name, prompt: Text(defaultName))
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Alla prima sincronizzazione il contenuto delle due cartelle viene unito: nessun file viene cancellato. Se uno stesso file è diverso nelle due cartelle, si tiene il più recente e l'altro viene conservato come copia in conflitto.")
                        if onRemovableStorage {
                            Text("Quando il disco esterno o il NAS non è collegato, la sincronizzazione viene sospesa e riprende da sola appena torna disponibile.")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Aggiungi") { add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(folderA == nil || folderB == nil || validationError != nil)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520)
    }

    private var defaultName: String {
        "\(folderA?.lastPathComponent ?? "A") ⇄ \(folderB?.lastPathComponent ?? "B")"
    }

    private func add() {
        guard let folderA, let folderB else { return }
        do {
            try model.addPair(a: folderA, b: folderB, name: name)
            dismiss()
        } catch {
            // Già mostrato da validationError.
        }
    }
}

private struct FolderPickerRow: View {
    @EnvironmentObject private var model: AppModel
    let side: Side
    @Binding var url: URL?

    var body: some View {
        let letter = Presentation.sideLetter(side)
        LabeledContent("Cartella \(letter)") {
            HStack(spacing: 8) {
                if let url {
                    let location = FolderLocation(path: url.path, volume: FolderLocation.volumeInfo(for: url), usesMarker: false)
                    Image(systemName: Presentation.volumeSymbol(location)).foregroundStyle(.secondary)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(url.lastPathComponent)
                        Text(Presentation.volumeDescription(location))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .help(url.path)
                }
                Button(url == nil ? "Scegli…" : "Cambia…") {
                    if let chosen = model.chooseFolder(message: String(localized: "Scegli la cartella \(letter)")) { url = chosen }
                }
            }
        }
    }
}
