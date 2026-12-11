import ClonyCore
import SwiftUI

struct PairDetailView: View {
    @EnvironmentObject private var model: AppModel
    let pair: SyncPair
    let state: PairState

    @State private var isRenaming = false
    @State private var newName = ""
    @State private var isConfirmingRemoval = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                banner
                if !state.decisions.isEmpty { DecisionsCard(pair: pair, decisions: state.decisions) }
                HStack(alignment: .top, spacing: 12) {
                    FolderCard(pair: pair, side: .a, availability: state.sides[.a])
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 48)
                    FolderCard(pair: pair, side: .b, availability: state.sides[.b])
                }
                stats
                history
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle(pair.name)
        .alert("Rinomina coppia", isPresented: $isRenaming) {
            TextField("Nome", text: $newName)
            Button("Salva") { model.rename(pair.id, to: newName) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Lascia vuoto per usare i nomi delle cartelle.")
        }
        .confirmationDialog("Rimuovere «\(pair.name)»?", isPresented: $isConfirmingRemoval) {
            Button("Rimuovi coppia", role: .destructive) { model.removePair(pair.id) }
        } message: {
            Text("Le cartelle e i file restano dove sono: Clony smette solo di sincronizzarli.")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pair.name).font(.title2.bold())
                HStack(spacing: 6) {
                    StatusIcon(pair: pair, state: state)
                    Text(Presentation.statusLine(pair, state))
                        .foregroundStyle(Presentation.statusColor(pair, state))
                }
                .font(.callout)
            }
            Spacer()
            Button {
                model.sync(pair.id)
            } label: {
                Label("Sincronizza ora", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .disabled(state.phase == .syncing || !state.bothAvailable)

            Button(pair.enabled ? "Metti in pausa" : "Riprendi") {
                model.setEnabled(pair.id, !pair.enabled)
            }

            Menu {
                Button("Rinomina…") {
                    newName = pair.customName ?? ""
                    isRenaming = true
                }
                Divider()
                Button("Rimuovi coppia…", role: .destructive) { isConfirmingRemoval = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    @ViewBuilder private var banner: some View {
        switch state.phase {
        case .needsConfirmation(let count):
            Banner(color: .orange, symbol: "trash") {
                Text("Questa sincronizzazione sposterebbe nel Cestino \(count) elementi.").bold()
                Text("Succede quando una delle due cartelle è stata svuotata, per errore o di proposito. Se non è quello che ti aspetti, controlla le cartelle prima di procedere. I file finiranno comunque nel Cestino.")
                Button("Procedi comunque") { model.sync(pair.id, force: true) }
                    .padding(.top, 4)
            }
        case .error(let message):
            Banner(color: .orange, symbol: "exclamationmark.triangle.fill") {
                Text("Ultima sincronizzazione con errori").bold()
                Text(message)
            }
        case .waiting where !state.needsAttention:
            Banner(color: .secondary, symbol: "pause.circle") {
                Text(Presentation.waitingReason(pair, state)).bold()
                Text("Nessun problema: le modifiche fatte nel frattempo vengono conservate e sincronizzate appena entrambe le cartelle sono di nuovo disponibili.")
            }
        default:
            EmptyView()
        }
    }

    private var stats: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow {
                Text("Ultima sincronizzazione").foregroundStyle(.secondary)
                Text(pair.lastSync.map { Presentation.relative($0) } ?? String(localized: "Mai"))
            }
            GridRow {
                Text("Esito").foregroundStyle(.secondary)
                Text(pair.lastSummary ?? "—")
            }
            GridRow {
                Text("Elementi sincronizzati").foregroundStyle(.secondary)
                Text(pair.trackedItems.map { $0.formatted() } ?? "—")
            }
        }
        .font(.callout)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cronologia").font(.headline)
            let entries = model.activity.filter { $0.pairID == pair.id }
            if entries.isEmpty {
                Text("Ancora nessuna attività.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(entries.prefix(50)) { entry in
                        ActivityRow(entry: entry, showPair: false)
                            .padding(.vertical, 6)
                        Divider()
                    }
                }
            }
        }
    }
}

private struct Banner<Content: View>: View {
    let color: Color
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).font(.title3)
            VStack(alignment: .leading, spacing: 4) { content }
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.1)))
    }
}

private struct FolderCard: View {
    @EnvironmentObject private var model: AppModel
    let pair: SyncPair
    let side: Side
    let availability: FolderAvailability?

    private var location: FolderLocation { pair.location(side) }

    var body: some View {
        let badge = Presentation.badge(availability, location: location)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: Presentation.volumeSymbol(location))
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cartella \(Presentation.sideLetter(side))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(location.folderName).font(.headline).lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(Presentation.volumeDescription(location)).font(.callout)
                Text(displayPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Label(badge.text, systemImage: badge.symbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(badge.color)

            if let explanation = badge.explanation {
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            actions
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(badge.color.opacity(availability?.url == nil ? 0.5 : 0.15)))
    }

    private var displayPath: String {
        let path = availability?.url?.path ?? location.path
        return (path as NSString).abbreviatingWithTildeInPath
    }

    @ViewBuilder private var actions: some View {
        HStack {
            switch availability {
            case .available:
                Button("Mostra nel Finder") { model.reveal(pair.id, side: side) }
            case .volumeNotMounted:
                if location.volume?.remountURL != nil {
                    Button("Connetti") { model.connect(pair.id, side: side) }
                }
                Button("Controlla di nuovo") { model.sync(pair.id) }
            case .folderMissing:
                Button("Individua…") { model.relocate(pair.id, side: side) }
            case .notRecognized:
                Button("Usa questa cartella") { model.trustFolder(pair.id, side: side) }
                Button("Individua…") { model.relocate(pair.id, side: side) }
            case nil:
                EmptyView()
            }
        }
        .controlSize(.small)
    }
}


/// Casi che Clony non decide da sola: eliminazioni su volumi senza Cestino (il file andrebbe perso
/// per sempre) e, se attivato, file modificati su entrambi i lati.
private struct DecisionsCard: View {
    @EnvironmentObject private var model: AppModel
    let pair: SyncPair
    let decisions: [PendingDecision]

    private var deletions: [PendingDecision] { decisions.filter { if case .deletion = $0.kind { return true } else { return false } } }
    private var conflicts: [PendingDecision] { decisions.filter { if case .conflict = $0.kind { return true } else { return false } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !deletions.isEmpty { deletionsBanner }
            if !conflicts.isEmpty { conflictsBanner }
        }
    }

    private var deletionsBanner: some View {
        let place: String = {
            guard case .deletion(let side) = deletions[0].kind else { return "" }
            return Presentation.placeName(pair.location(side), side: side)
        }()
        return Banner(color: .orange, symbol: "questionmark.folder") {
            Text("\(deletions.count) elementi cancellati sull'altro lato").bold()
            Text("\(place) non ha il Cestino: Clony non li cancella da sola. Scegli se ricopiarli sull'altro lato oppure eliminarli definitivamente.")
            rows(deletions) { decision in
                Button("Ricopia") { model.resolve(pair.id, [(decision, .restore)]) }
                Button("Elimina…") { model.resolve(pair.id, [(decision, .deletePermanently)]) }
            }
            HStack {
                Button("Ricopia tutti") { model.resolve(pair.id, deletions.map { ($0, Resolution.restore) }) }
                Button("Elimina tutti…", role: .destructive) { model.resolve(pair.id, deletions.map { ($0, Resolution.deletePermanently) }) }
            }
        }
    }

    private var conflictsBanner: some View {
        Banner(color: .orange, symbol: "arrow.triangle.merge") {
            Text("\(conflicts.count) file modificati su entrambi i lati").bold()
            Text("Scegli quale versione tenere: l'altra resta su entrambi i lati come «copia in conflitto», quindi non si perde nulla.")
            rows(conflicts) { decision in
                Button("Tieni A") { model.resolve(pair.id, [(decision, .keep(.a))]) }
                Button("Tieni B") { model.resolve(pair.id, [(decision, .keep(.b))]) }
            }
            Button("Tieni i più recenti") {
                model.resolve(pair.id, conflicts.compactMap { d in
                    if case .conflict(let newer) = d.kind { return (d, Resolution.keep(newer)) } else { return nil }
                })
            }
        }
    }

    private func rows<Buttons: View>(_ list: [PendingDecision], @ViewBuilder buttons: @escaping (PendingDecision) -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(list.prefix(30)) { decision in
                HStack {
                    Image(systemName: decision.isDirectory ? "folder" : "doc").foregroundStyle(.secondary)
                    Text(decision.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    buttons(decision)
                }
                .controlSize(.small)
            }
            if list.count > 30 { Text("… e altri \(list.count - 30)").foregroundStyle(.secondary) }
        }
        .font(.callout)
        .padding(.vertical, 4)
    }
}
