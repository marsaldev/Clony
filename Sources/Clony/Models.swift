import ClonyCore
import Foundation

struct SyncPair: Codable, Identifiable, Equatable {
    var id = UUID()
    var a: FolderLocation
    var b: FolderLocation
    var customName: String?
    var enabled = true
    var lastSync: Date?
    var lastSummary: String?
    var trackedItems: Int?

    init(a: FolderLocation, b: FolderLocation, customName: String?) {
        self.a = a
        self.b = b
        self.customName = customName
    }

    var name: String {
        if let customName, !customName.trimmingCharacters(in: .whitespaces).isEmpty { return customName }
        return "\(a.folderName) ⇄ \(b.folderName)"
    }

    func location(_ side: Side) -> FolderLocation { side == .a ? a : b }

    // La versione 0.1 salvava solo `pathA` e `pathB`.
    private enum CodingKeys: String, CodingKey {
        case id, a, b, customName, enabled, lastSync, lastSummary, trackedItems, pathA, pathB
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        if let a = try c.decodeIfPresent(FolderLocation.self, forKey: .a),
           let b = try c.decodeIfPresent(FolderLocation.self, forKey: .b) {
            self.a = a
            self.b = b
        } else {
            a = FolderLocation.capture(URL(fileURLWithPath: try c.decode(String.self, forKey: .pathA)))
            b = FolderLocation.capture(URL(fileURLWithPath: try c.decode(String.self, forKey: .pathB)))
        }
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        lastSync = try c.decodeIfPresent(Date.self, forKey: .lastSync)
        lastSummary = try c.decodeIfPresent(String.self, forKey: .lastSummary)
        trackedItems = try c.decodeIfPresent(Int.self, forKey: .trackedItems)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(a, forKey: .a)
        try c.encode(b, forKey: .b)
        try c.encodeIfPresent(customName, forKey: .customName)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(lastSync, forKey: .lastSync)
        try c.encodeIfPresent(lastSummary, forKey: .lastSummary)
        try c.encodeIfPresent(trackedItems, forKey: .trackedItems)
    }
}

extension FolderLocation {
    var folderName: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? (volume?.name ?? path) : name
    }
}

struct PairState {
    enum Phase: Equatable {
        case idle
        case syncing
        /// Almeno una delle due cartelle non è disponibile.
        case waiting
        case needsConfirmation(Int)
        case error(String)
    }

    var phase: Phase = .idle
    /// Controllo di routine (timer, volumi) ancora senza operazioni da fare: non va mostrato come
    /// sincronizzazione. Diventa `false` appena il piano contiene delle operazioni.
    var quiet = false
    /// Eliminazioni che Clony non può fare da sola (volume senza Cestino): aspettano una scelta.
    var decisions: [PendingDecision] = []
    /// nil finché la disponibilità non è stata verificata.
    var sides: [Side: FolderAvailability] = [:]

    /// Sincronizzazione che l'utente deve vedere: non un controllo di routine che non ha trovato nulla.
    var isBusy: Bool { phase == .syncing && !quiet }

    var bothAvailable: Bool { sides[.a]?.url != nil && sides[.b]?.url != nil }

    /// Una cartella spostata o non riconosciuta richiede un intervento; un disco scollegato no.
    var needsAttention: Bool {
        if !decisions.isEmpty { return true }
        switch phase {
        case .needsConfirmation, .error: return true
        default:
            return sides.values.contains {
                switch $0 {
                case .folderMissing, .notRecognized: return true
                default: return false
                }
            }
        }
    }
}

struct ActivityEntry: Codable, Identifiable {
    enum Kind: String, Codable { case info, warning, error }

    var id = UUID()
    var date = Date()
    var pairID: UUID
    var pairName: String
    var message: String
    var kind: Kind
    /// Elenco delle singole operazioni sui file.
    var details: [String] = []
}

enum SidebarItem: Hashable {
    case pair(UUID)
    case activity
    case settings
}

enum Storage {
    /// `CLONY_SUPPORT_DIR` permette di provare l'app senza toccare la configurazione reale.
    static var supportDirectory: URL {
        let dir = ProcessInfo.processInfo.environment["CLONY_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Clony", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func snapshotURL(for id: UUID) -> URL {
        supportDirectory.appendingPathComponent("state/\(id.uuidString).json")
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: supportDirectory.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(value).write(to: supportDirectory.appendingPathComponent(name), options: .atomic)
    }
}
