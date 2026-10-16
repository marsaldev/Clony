import ClonyCore
import SwiftUI

/// Testi, colori e simboli condivisi tra la finestra principale e la barra dei menu.
enum Presentation {
    static func sideLetter(_ side: Side) -> String { side == .a ? "A" : "B" }

    /// Nome breve del luogo in cui si trova una cartella, es. «Disco "Extreme SSD"».
    static func placeName(_ location: FolderLocation, side: Side) -> String {
        guard let volume = location.volume else { return "Cartella \(sideLetter(side))" }
        return volume.isNetwork ? "NAS «\(volume.name)»" : "Disco «\(volume.name)»"
    }

    static func volumeDescription(_ location: FolderLocation) -> String {
        guard let volume = location.volume else { return "Su questo Mac" }
        if volume.isNetwork {
            let host = volume.remountURL?.host.map { " su \($0)" } ?? ""
            return "Share di rete «\(volume.name)»\(host)"
        }
        return "Disco esterno «\(volume.name)»"
    }

    static func volumeSymbol(_ location: FolderLocation) -> String {
        guard let volume = location.volume else { return "internaldrive" }
        return volume.isNetwork ? "server.rack" : "externaldrive"
    }

    struct Badge {
        let text: String
        let symbol: String
        let color: Color
        let explanation: String?
    }

    static func badge(_ availability: FolderAvailability?, location: FolderLocation) -> Badge {
        switch availability {
        case nil:
            return Badge(text: "Verifica…", symbol: "ellipsis.circle", color: .secondary, explanation: nil)
        case .available:
            return Badge(text: "Disponibile", symbol: "checkmark.circle.fill", color: .green, explanation: nil)
        case .volumeNotMounted:
            if location.volume?.isNetwork == true {
                return Badge(
                    text: "Non raggiungibile", symbol: "network.slash", color: .secondary,
                    explanation: "La share non è montata. La sincronizzazione riprende da sola appena torna disponibile.")
            }
            return Badge(
                text: "Disco non collegato", symbol: "externaldrive.badge.xmark", color: .secondary,
                explanation: "Collega il disco: la sincronizzazione riprende da sola e recupera le modifiche fatte nel frattempo.")
        case .folderMissing:
            return Badge(
                text: "Cartella non trovata", symbol: "folder.badge.questionmark", color: .orange,
                explanation: "Il disco è collegato ma la cartella non c'è più: forse è stata spostata o rinominata.")
        case .notRecognized:
            return Badge(
                text: "Cartella non riconosciuta", symbol: "exclamationmark.triangle.fill", color: .orange,
                explanation: "C'è una cartella con questo nome ma manca il file .clony: potrebbe essere stata ricreata o sostituita. Per sicurezza la sincronizzazione è sospesa.")
        }
    }

    /// Perché una coppia è in attesa, es. "Disco «Backup» non collegato".
    static func waitingReason(_ pair: SyncPair, _ state: PairState) -> String {
        let reasons: [String] = [Side.a, .b].compactMap { side in
            let location = pair.location(side)
            switch state.sides[side] {
            case .volumeNotMounted:
                return location.volume?.isNetwork == true
                    ? "\(placeName(location, side: side)) non raggiungibile"
                    : "\(placeName(location, side: side)) non collegato"
            case .folderMissing: return "cartella \(sideLetter(side)) non trovata"
            case .notRecognized: return "cartella \(sideLetter(side)) non riconosciuta"
            default: return nil
            }
        }
        guard let first = reasons.first else { return "In attesa" }
        let text = ([first.prefix(1).uppercased() + first.dropFirst()] + reasons.dropFirst()).joined(separator: " e ")
        return text
    }

    static func statusLine(_ pair: SyncPair, _ state: PairState) -> String {
        switch state.phase {
        case .syncing:
            return state.sides.isEmpty ? "Verifica in corso…" : "Sincronizzazione in corso…"
        case .waiting:
            return (pair.enabled ? "" : "In pausa · ") + waitingReason(pair, state)
        case .needsConfirmation(let count):
            return "Da confermare: \(count) elementi da spostare nel Cestino"
        case .error(let message):
            return message
        case .idle:
            if !pair.enabled { return "In pausa" }
            guard let date = pair.lastSync else { return "Mai sincronizzata" }
            return "Aggiornata \(relative(date))"
        }
    }

    static func relative(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "alle \(time)" }
        if Calendar.current.isDateInYesterday(date) { return "ieri alle \(time)" }
        return "il \(date.formatted(date: .abbreviated, time: .omitted)) alle \(time)"
    }

    static func statusColor(_ pair: SyncPair, _ state: PairState) -> Color {
        state.needsAttention ? .orange : .secondary
    }
}

struct StatusIcon: View {
    let pair: SyncPair
    let state: PairState

    var body: some View {
        Group {
            if state.phase == .syncing {
                ProgressView().controlSize(.small)
            } else if state.needsAttention {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if !pair.enabled {
                Image(systemName: "pause.circle").foregroundStyle(.secondary)
            } else if state.phase == .waiting {
                let network = [Side.a, .b].contains { state.sides[$0] == .volumeNotMounted && pair.location($0).volume?.isNetwork == true }
                Image(systemName: network ? "network.slash" : "externaldrive.badge.xmark").foregroundStyle(.secondary)
            } else if state.sides.isEmpty {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .frame(width: 18, height: 18)
    }
}
