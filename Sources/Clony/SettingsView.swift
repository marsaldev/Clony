import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Generali") {
                Picker("Lingua", selection: $model.language) {
                    Text("Automatica (lingua di sistema)").tag("")
                    Divider()
                    ForEach(AppLanguage.supported, id: \.code) { language in
                        Text(verbatim: language.name).tag(language.code)
                    }
                }
                if model.language != model.launchLanguage {
                    HStack {
                        Text("La nuova lingua verrà usata al prossimo avvio di Clony.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Riavvia ora") { AppLanguage.relaunch() }
                            .controlSize(.small)
                    }
                }
                Toggle("Avvia Clony al login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                Picker("Controllo periodico", selection: $model.periodicMinutes) {
                    Text("Ogni minuto").tag(1)
                    Text("Ogni 5 minuti").tag(5)
                    Text("Ogni 15 minuti").tag(15)
                    Text("Ogni 30 minuti").tag(30)
                    Text("Ogni ora").tag(60)
                }
                Toggle("Chiedi cosa fare con i conflitti", isOn: $model.askOnConflict)
                Text("Quando lo stesso file è stato modificato su entrambi i lati. Se è disattivato, Clony tiene la versione più recente e conserva l'altra come «copia in conflitto». Se è attivo, il file aspetta la tua scelta nella pagina della coppia. In entrambi i casi nessuna versione va persa.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Le modifiche vengono sincronizzate appena avvengono. Il controllo periodico serve per le share di rete, dove macOS non sempre segnala le modifiche, e per accorgersi di un NAS tornato raggiungibile. Per le coppie con una share di rete, che si scansionano più lentamente, si controlla al massimo ogni 30 minuti.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Dischi esterni e NAS") {
                Text("Clony riconosce dischi e share anche se vengono montati con un nome diverso (ad esempio «Backup 1»). Per sicurezza ogni cartella sincronizzata contiene un piccolo file nascosto .clony: se manca, la cartella non viene toccata finché non confermi che è quella giusta.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Dati") {
                LabeledContent("Configurazione e cronologia") {
                    Button("Mostra nel Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Storage.supportDirectory])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Impostazioni")
    }
}
