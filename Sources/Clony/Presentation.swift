import ClonyCore
import SwiftUI

/// Testi, colori e simboli condivisi tra la finestra principale e la barra dei menu.
enum Presentation {
    static func sideLetter(_ side: Side) -> String { side == .a ? "A" : "B" }

    /// Nome breve del luogo in cui si trova una cartella, es. «Disco "Extreme SSD"».
    static func placeName(_ location: FolderLocation, side: Side) -> String {
        guard let volume = location.volume else { return String(localized: "Cartella \(sideLetter(side))") }
        return volume.isNetwork ? String(localized: "NAS «\(volume.name)»") : String(localized: "Disco «\(volume.name)»")
    }

    static func volumeDescription(_ location: FolderLocation) -> String {
        guard let volume = location.volume else { return String(localized: "Su questo Mac") }
        if volume.isNetwork {
            if let host = volume.remountURL?.host { return String(localized: "Share di rete «\(volume.name)» su \(host)") }
            return String(localized: "Share di rete «\(volume.name)»")
        }
        return String(localized: "Disco esterno «\(volume.name)»")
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
            return Badge(text: String(localized: "Verifica…"), symbol: "ellipsis.circle", color: .secondary, explanation: nil)
        case .available:
            return Badge(text: String(localized: "Disponibile"), symbol: "checkmark.circle.fill", color: .green, explanation: nil)
        case .volumeNotMounted:
            if location.volume?.isNetwork == true {
                return Badge(
                    text: String(localized: "Non raggiungibile"), symbol: "network.slash", color: .secondary,
                    explanation: String(localized: "La share non è montata. La sincronizzazione riprende da sola appena torna disponibile."))
            }
            return Badge(
                text: String(localized: "Disco non collegato"), symbol: "externaldrive.badge.xmark", color: .secondary,
                explanation: String(localized: "Collega il disco: la sincronizzazione riprende da sola e recupera le modifiche fatte nel frattempo."))
        case .folderMissing:
            return Badge(
                text: String(localized: "Cartella non trovata"), symbol: "folder.badge.questionmark", color: .orange,
                explanation: String(localized: "Il disco è collegato ma la cartella non c'è più: forse è stata spostata o rinominata."))
        case .notRecognized:
            return Badge(
                text: String(localized: "Cartella non riconosciuta"), symbol: "exclamationmark.triangle.fill", color: .orange,
                explanation: String(localized: "C'è una cartella con questo nome ma manca il file .clony: potrebbe essere stata ricreata o sostituita. Per sicurezza la sincronizzazione è sospesa."))
        }
    }

    /// Perché una coppia è in attesa, es. "Disco «Backup» non collegato".
    static func waitingReason(_ pair: SyncPair, _ state: PairState) -> String {
        let reasons: [String] = [Side.a, .b].compactMap { side in
            let location = pair.location(side)
            switch state.sides[side] {
            case .volumeNotMounted:
                let place = placeName(location, side: side)
                return location.volume?.isNetwork == true
                    ? String(localized: "\(place) non raggiungibile")
                    : String(localized: "\(place) non collegato")
            case .folderMissing: return String(localized: "cartella \(sideLetter(side)) non trovata")
            case .notRecognized: return String(localized: "cartella \(sideLetter(side)) non riconosciuta")
            default: return nil
            }
        }
        guard let first = reasons.first else { return String(localized: "In attesa") }
        // I lati sono solo due, quindi al massimo due motivi.
        let text = reasons.count > 1 ? String(localized: "\(first) e \(reasons[1])") : first
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func statusLine(_ pair: SyncPair, _ state: PairState) -> String {
        // Un controllo di routine che non ha trovato nulla da fare si mostra come stato normale.
        switch state.isBusy || state.phase != .syncing ? state.phase : .idle {
        case .syncing:
            return state.sides.isEmpty ? String(localized: "Verifica in corso…") : String(localized: "Sincronizzazione in corso…")
        case .waiting:
            let reason = waitingReason(pair, state)
            return pair.enabled ? reason : String(localized: "In pausa · \(reason)")
        case .needsConfirmation(let count):
            return String(localized: "Da confermare: \(count) elementi da spostare nel Cestino")
        case .error(let message):
            return message
        case .idle:
            if !pair.enabled { return String(localized: "In pausa") }
            if !state.decisions.isEmpty { return String(localized: "Da decidere: \(state.decisions.count) elementi cancellati") }
            guard let date = pair.lastSync else { return String(localized: "Mai sincronizzata") }
            let when = relative(date)
            return String(localized: "Aggiornata \(when)")
        }
    }

    static func relative(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return String(localized: "alle \(time)") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "ieri alle \(time)") }
        let day = date.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "il \(day) alle \(time)")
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
            if state.isBusy {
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
