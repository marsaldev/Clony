import SwiftUI

struct ActivityView: View {
    @EnvironmentObject private var model: AppModel
    @State private var onlyProblems = false
    @State private var isConfirmingClear = false

    private var entries: [ActivityEntry] {
        onlyProblems ? model.activity.filter { $0.kind != .info } : model.activity
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    onlyProblems ? "Nessun problema" : "Nessuna attività",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Qui compariranno le sincronizzazioni, i dischi collegati e scollegati e gli eventuali errori."))
            } else {
                List(entries) { entry in
                    ActivityRow(entry: entry, showPair: true)
                }
            }
        }
        .navigationTitle("Attività")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $onlyProblems) {
                    Label("Solo problemi", systemImage: "exclamationmark.triangle")
                }
                .help("Mostra solo avvisi ed errori")
                Button {
                    isConfirmingClear = true
                } label: {
                    Label("Svuota", systemImage: "trash")
                }
                .help("Svuota la cronologia")
                .disabled(model.activity.isEmpty)
            }
        }
        .confirmationDialog("Svuotare la cronologia?", isPresented: $isConfirmingClear) {
            Button("Svuota", role: .destructive) { model.clearActivity() }
        }
    }
}

struct ActivityRow: View {
    let entry: ActivityEntry
    let showPair: Bool

    var body: some View {
        if entry.details.isEmpty {
            summary
        } else {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(entry.details.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, 26)
                .padding(.vertical, 4)
            } label: {
                summary
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.message)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        let date = entry.date.formatted(date: .abbreviated, time: .shortened)
        return showPair ? "\(entry.pairName) · \(date)" : date
    }

    private var symbol: String {
        switch entry.kind {
        case .info: return "arrow.triangle.2.circlepath"
        case .warning: return "exclamationmark.circle"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch entry.kind {
        case .info: return .secondary
        case .warning: return .orange
        case .error: return .red
        }
    }
}
