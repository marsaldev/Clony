import Foundation

public enum SyncError: LocalizedError, Equatable {
    case rootMissing(String)
    case sameOrNestedRoots
    case scanFailed(String, String)
    case massDeletion(Int)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .rootMissing(let p): return String(localized: "Cartella non disponibile: \(p)")
        case .sameOrNestedRoots: return String(localized: "Le due cartelle coincidono o una è contenuta nell'altra")
        case .scanFailed(let p, let msg): return String(localized: "Lettura fallita di \(p): \(msg)")
        case .massDeletion(let n): return String(localized: "La sincronizzazione cancellerebbe \(n) elementi")
        case .cancelled: return String(localized: "Sincronizzazione interrotta")
        }
    }
}

public struct SyncOptions: Sendable {
    /// Esegue anche se la sincronizzazione cancellerebbe gran parte dei file.
    public var allowMassDeletion = false
    /// Calcola le operazioni senza eseguirle.
    public var dryRun = false
    /// Un file modificato su entrambi i lati non viene risolto da solo: resta in attesa di una scelta.
    public var askOnConflict = false
    /// Chiamata appena il piano è pronto, con il numero di operazioni da eseguire (anche 0).
    /// Permette all'app di mostrare l'avanzamento solo quando c'è davvero qualcosa da fare.
    public var onPlanned: (@Sendable (Int) -> Void)?
    public init(allowMassDeletion: Bool = false, dryRun: Bool = false, askOnConflict: Bool = false,
                onPlanned: (@Sendable (Int) -> Void)? = nil) {
        self.allowMassDeletion = allowMassDeletion
        self.dryRun = dryRun
        self.askOnConflict = askOnConflict
        self.onPlanned = onPlanned
    }
}

/// Come risolvere un caso che Clony non decide da sola.
public enum Resolution: Sendable {
    /// Eliminazione: ricopia l'elemento sul lato dove è stato cancellato.
    case restore
    /// Eliminazione: cancella l'elemento anche dove resta, senza passare dal Cestino.
    case deletePermanently
    /// Conflitto: si tiene la versione di questo lato; l'altra resta come "copia in conflitto", senza perdere nulla.
    case keep(Side)
}

/// Caso che aspetta una scelta dell'utente.
public struct PendingDecision: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Cancellato su un lato e invariato sull'altro, ma il volume non ha il Cestino
        /// (tipicamente una share di rete). `remainsOn` è il lato in cui esiste ancora.
        case deletion(remainsOn: Side)
        /// Modificato su entrambi i lati. `newer` è il lato con la modifica più recente.
        case conflict(newer: Side)
    }

    public var id: String { path }
    public let path: String
    public let kind: Kind
    public let isDirectory: Bool
}

public struct SyncReport: Sendable {
    public var copiedToA = 0, copiedToB = 0
    public var deletedFromA = 0, deletedFromB = 0
    public var conflicts = 0
    /// Operazioni rimandate perché un file è cambiato tra la scansione e il momento di agire.
    public var skipped = 0
    /// Elementi presenti nelle cartelle al termine della sincronizzazione.
    public var trackedItems = 0
    public var log: [String] = []
    public var errors: [String] = []
    /// Eliminazioni in attesa di una scelta dell'utente: restano tali finché non si risolvono.
    public var pendingDecisions: [PendingDecision] = []

    public var totalChanges: Int { copiedToA + copiedToB + deletedFromA + deletedFromB + conflicts }

    public var summary: String {
        if totalChanges == 0 { return errors.isEmpty ? String(localized: "Già sincronizzate") : String(localized: "\(errors.count) errori") }
        var parts: [String] = []
        if copiedToB > 0 { parts.append("\(copiedToB) → B") }
        if copiedToA > 0 { parts.append("\(copiedToA) → A") }
        let deleted = deletedFromA + deletedFromB
        if deleted > 0 { parts.append(String(localized: "\(deleted) cestinati")) }
        if conflicts > 0 { parts.append(String(localized: "\(conflicts) conflitti")) }
        if !errors.isEmpty { parts.append(String(localized: "\(errors.count) errori")) }
        return parts.joined(separator: ", ")
    }
}

/// Stato di ogni percorso al termine dell'ultima sincronizzazione riuscita, per ciascun lato.
/// Serve a distinguere "creato su A" da "cancellato su B".
struct SnapshotEntry: Codable {
    var a: FileMeta?
    var b: FileMeta?
}

typealias Snapshot = [String: SnapshotEntry]

/// Sincronizzazione bidirezionale tra due cartelle.
///
/// Regole:
/// - nuovo o modificato su un solo lato → copiato sull'altro;
/// - cancellato su un lato e invariato sull'altro → spostato nel Cestino anche sull'altro;
/// - cancellato su un lato ma modificato sull'altro → vince la modifica (viene ricopiato);
/// - modificato su entrambi → vince il più recente, l'altra versione resta come "copia in conflitto".
public final class SyncEngine: @unchecked Sendable {
    public let rootA: URL
    public let rootB: URL
    let snapshotURL: URL
    private let fm = FileManager.default

    public init(rootA: URL, rootB: URL, snapshotURL: URL) {
        self.rootA = rootA
        self.rootB = rootB
        self.snapshotURL = snapshotURL
    }

    enum Action {
        case copy(from: Side)
        case delete(on: Side)
        case conflict(winner: Side)
    }

    public static func validateRoots(_ a: URL, _ b: URL) throws {
        for root in [a, b] {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                throw SyncError.rootMissing(root.path)
            }
        }
        let pa = a.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let pb = b.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        if pa.hasPrefix(pb) || pb.hasPrefix(pa) { throw SyncError.sameOrNestedRoots }
    }

    /// Il file è cambiato dopo la scansione: l'operazione viene rimandata al prossimo giro,
    /// che lo confronterà di nuovo da capo.
    private struct ChangedSinceScan: Error {}

    /// L'elemento non si può spostare nel Cestino: serve una scelta dell'utente.
    private struct NeedsDecision: Error {}

    /// Il volume ha un Cestino? Le share di rete di solito no.
    private func canTrash(_ url: URL) -> Bool {
        (try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil
    }

    public func run(options: SyncOptions = SyncOptions(), cancellation: CancellationFlag? = nil) throws -> SyncReport {
        try Self.validateRoots(rootA, rootB)
        // Le coppie che condividono una cartella (es. A↔Hub e B↔Hub) si danno il turno.
        return try FolderLock.shared.withLock([rootA, rootB], cancellation: cancellation) {
            try runLocked(options: options, cancellation: cancellation)
        }
    }

    private func runLocked(options: SyncOptions, cancellation: CancellationFlag?) throws -> SyncReport {
        let matcher = PathMatcher(rootA: rootA, rootB: rootB)
        let raw: [Side: [String: FileMeta]] = [
            .a: try Scanner.scan(rootA, cancellation: cancellation),
            .b: try Scanner.scan(rootB, cancellation: cancellation),
        ]
        let matched = matcher.match(raw)
        let scans = matched.scans
        let snapshot = matcher.rekey(loadSnapshot(), canonical: matched.canonical)
        var report = SyncReport()
        for (side, paths) in matched.collisions {
            let letter = side == .a ? "A" : "B"
            let list = paths.joined(separator: ", ")
            report.errors.append(String(localized: "\(list) (\(letter)): nomi che differiscono solo per maiuscole o minuscole: sull'altro lato coinciderebbero. Ignorati finché non ne resta uno solo"))
        }

        let plan = makePlan(scans: scans, snapshot: snapshot, report: &report)

        let deletions = plan.filter { if case .delete = $0.1 { return true } else { return false } }.count
        let synced = snapshot.values.filter { $0.a != nil && $0.b != nil }.count
        if !options.allowMassDeletion && deletions >= 10 && deletions * 2 > synced {
            throw SyncError.massDeletion(deletions)
        }

        let finalPlan = collapseDirectoryDeletions(plan, scans: scans)
        options.onPlanned?(finalPlan.count)

        if options.dryRun {
            for (path, action) in finalPlan { report.log.append(describe(action, path, scans: scans)) }
            return report
        }

        // Percorsi per cui si tiene la voce del vecchio snapshot: operazioni fallite o rimandate.
        var failed = Set<String>()
        for (path, action) in finalPlan {
            if cancellation?.isCancelled == true { throw SyncError.cancelled }
            do {
                // Tra la scansione e questo momento i file possono essere cambiati (l'utente o un'altra app
                // che scrive): si agisce solo se sono ancora come il piano li ha visti.
                try ensureUnchanged(action, path, scans: scans, raw: raw, matcher: matcher)
                switch action {
                case .copy(let from):
                    if scans[from]![path]!.isDirectory {
                        try fm.createDirectory(at: url(from.other, path), withIntermediateDirectories: true)
                    } else {
                        let source = scans[from]![path], dest = scans[from.other]![path]
                        try atomicCopy(url(from, path), to: url(from.other, path)) {
                            self.isUnchanged(from, path, since: source) && self.isUnchanged(from.other, path, since: dest)
                        }
                    }
                    if from == .a { report.copiedToB += 1 } else { report.copiedToA += 1 }
                case .delete(let side):
                    let target = url(side, path)
                    guard canTrash(target) else {
                        report.pendingDecisions.append(PendingDecision(path: path, kind: .deletion(remainsOn: side), isDirectory: scans[side]![path]!.isDirectory))
                        throw NeedsDecision()
                    }
                    try fm.trashItem(at: target, resultingItemURL: nil)
                    if side == .a { report.deletedFromA += 1 } else { report.deletedFromB += 1 }
                case .conflict(let winner):
                    if options.askOnConflict {
                        report.pendingDecisions.append(PendingDecision(path: path, kind: .conflict(newer: winner), isDirectory: false))
                        throw NeedsDecision()
                    }
                    try resolveConflict(path, winner: winner, winnerMeta: scans[winner]![path]!)
                    report.conflicts += 1
                }
                report.log.append(describe(action, path, scans: scans))
            } catch is ChangedSinceScan {
                failed.formUnion(affectedPaths(path, action, scans: scans))
                report.skipped += 1
                report.log.append(String(localized: "Rimandato, modificato durante la sincronizzazione") + "  \(path)")
            } catch is NeedsDecision {
                // Si tiene la voce del vecchio snapshot: finché l'utente non sceglie, la proposta resta la stessa.
                failed.formUnion(affectedPaths(path, action, scans: scans))
            } catch {
                failed.formUnion(affectedPaths(path, action, scans: scans))
                report.errors.append("\(path): \(error.localizedDescription)")
            }
        }

        let newSnapshot = try rebuildSnapshot(old: snapshot, failed: failed, matcher: matcher, cancellation: cancellation)
        try saveSnapshot(newSnapshot)
        report.trackedItems = newSnapshot.count
        return report
    }

    // MARK: - Decisioni dell'utente

    /// Applica le scelte dell'utente. Restituisce gli errori, uno per elemento non risolto.
    /// Un elemento già cambiato nel frattempo viene lasciato com'è: la prossima sincronizzazione lo rivaluta.
    public func resolve(_ choices: [(decision: PendingDecision, resolution: Resolution)]) throws -> [String] {
        try Self.validateRoots(rootA, rootB)
        return try FolderLock.shared.withLock([rootA, rootB], cancellation: nil) {
            var snapshot = loadSnapshot()
            var errors: [String] = []
            for (decision, resolution) in choices {
                let path = decision.path
                do {
                    switch (decision.kind, resolution) {
                    case (.conflict, .keep(let winner)):
                        // Entrambe le versioni devono esserci ancora: altrimenti la prossima sincronizzazione rivaluta.
                        guard case .present(let meta) = Scanner.current(url(winner, path)),
                              case .present = Scanner.current(url(winner.other, path)) else { continue }
                        try resolveConflict(path, winner: winner, winnerMeta: meta)
                    case (.deletion(let from), .restore), (.deletion(let from), .deletePermanently):
                        let source = url(from, path)
                        guard case .present = Scanner.current(source), case .missing = Scanner.current(url(from.other, path)) else { continue }
                        if case .deletePermanently = resolution {
                            try fm.removeItem(at: source)
                        } else {
                            try atomicCopy(source, to: url(from.other, path)) {
                                if case .missing = Scanner.current(self.url(from.other, path)) { return true } else { return false }
                            }
                        }
                    default:
                        continue
                    }
                    // Senza voce nello snapshot i due lati vengono confrontati da zero al prossimo giro.
                    let prefix = path + "/"
                    for key in snapshot.keys where key == path || key.hasPrefix(prefix) { snapshot.removeValue(forKey: key) }
                } catch is ChangedSinceScan {
                    continue
                } catch {
                    errors.append("\(path): \(error.localizedDescription)")
                }
            }
            try saveSnapshot(snapshot)
            return errors
        }
    }

    // MARK: - Piano

    private func makePlan(scans: [Side: [String: FileMeta]], snapshot: Snapshot, report: inout SyncReport) -> [(String, Action)] {
        let scanA = scans[.a]!, scanB = scans[.b]!
        // L'ordinamento garantisce che una cartella preceda il proprio contenuto.
        let allPaths = Set(scanA.keys).union(scanB.keys).union(snapshot.keys).sorted()
        var plan: [(String, Action)] = []

        for path in allPaths {
            let a = scanA[path], b = scanB[path], s = snapshot[path]
            let wasSynced = s?.a != nil && s?.b != nil

            switch (a, b) {
            case (nil, nil):
                continue
            case (let a?, nil):
                plan.append((path, wasSynced && a.sameAsBefore(s?.a) ? .delete(on: .a) : .copy(from: .a)))
            case (nil, let b?):
                plan.append((path, wasSynced && b.sameAsBefore(s?.b) ? .delete(on: .b) : .copy(from: .b)))
            case (let a?, let b?):
                if a.isDirectory && b.isDirectory { continue }
                if a.isDirectory != b.isDirectory {
                    report.errors.append(String(localized: "\(path): è una cartella da un lato e un file dall'altro, ignorato"))
                    continue
                }
                let changedA = !a.sameAsBefore(s?.a), changedB = !b.sameAsBefore(s?.b)
                if !changedA && !changedB { continue }
                if changedA && !changedB {
                    plan.append((path, .copy(from: .a)))
                } else if changedB && !changedA {
                    plan.append((path, .copy(from: .b)))
                } else if a.looksIdentical(to: b)
                            || (a.size == b.size && Scanner.filesEqual(url(.a, path), url(.b, path))) {
                    continue
                } else {
                    plan.append((path, .conflict(winner: a.mtime >= b.mtime ? .a : .b)))
                }
            }
        }
        return plan
    }

    /// Una cartella da cancellare va nel Cestino in un colpo solo, ma solo se anche tutto il suo
    /// contenuto è da cancellare. Se dentro c'è qualcosa di modificato, la cartella resta
    /// (e il contenuto modificato viene ricopiato sull'altro lato).
    private func collapseDirectoryDeletions(_ plan: [(String, Action)], scans: [Side: [String: FileMeta]]) -> [(String, Action)] {
        var toDelete: [Side: Set<String>] = [.a: [], .b: []]
        for (path, action) in plan { if case .delete(let side) = action { toDelete[side]!.insert(path) } }

        var covered = Set<String>()
        var result: [(String, Action)] = []
        for (path, action) in plan {
            if covered.contains(path) { continue }
            if case .delete(let side) = action, scans[side]![path]!.isDirectory {
                let prefix = path + "/"
                let descendants = scans[side]!.keys.filter { $0.hasPrefix(prefix) }
                if descendants.allSatisfy({ toDelete[side]!.contains($0) }) {
                    covered.formUnion(descendants)
                    result.append((path, action))
                }
                continue
            }
            result.append((path, action))
        }
        return result
    }

    private func describe(_ action: Action, _ path: String, scans: [Side: [String: FileMeta]]) -> String {
        switch action {
        case .copy(let from): return from == .a ? "A → B  \(path)" : "B → A  \(path)"
        case .delete(let side):
            let letter = side == .a ? "A" : "B"
            return String(localized: "Cestino (\(letter))") + "  \(path)"
        case .conflict(let winner):
            let letter = winner == .a ? "A" : "B"
            return String(localized: "Conflitto (vince \(letter))") + "  \(path)"
        }
    }

    // MARK: - Verifiche prima di agire

    /// Vero se l'elemento è ancora com'era nella scansione (`nil` = non esisteva).
    private func isUnchanged(_ side: Side, _ path: String, since expected: FileMeta?) -> Bool {
        switch Scanner.current(url(side, path)) {
        case .present(let meta): return expected.map { meta.unchangedSinceScan($0) } ?? false
        case .missing: return expected == nil
        case .unreadable: return false
        }
    }

    private func ensureUnchanged(_ action: Action, _ path: String, scans: [Side: [String: FileMeta]],
                                 raw: [Side: [String: FileMeta]], matcher: PathMatcher) throws {
        let unchanged: Bool
        switch action {
        case .copy(let from):
            // Creare una cartella non può far perdere nulla.
            if scans[from]![path]!.isDirectory { return }
            unchanged = isUnchanged(from, path, since: scans[from]![path])
                && isUnchanged(from.other, path, since: scans[from.other]![path])
        case .delete(let side):
            unchanged = isUnchanged(side, path, since: scans[side]![path])
                && isUnchanged(side.other, path, since: nil)
                && (!scans[side]![path]!.isDirectory || subtreeUnchanged(side, path, raw: raw[side]!, matcher: matcher))
        case .conflict:
            unchanged = isUnchanged(.a, path, since: scans[.a]![path]) && isUnchanged(.b, path, since: scans[.b]![path])
        }
        if !unchanged { throw ChangedSinceScan() }
    }

    /// Una cartella va nel Cestino tutta intera: niente al suo interno deve essere comparso o cambiato.
    /// Il confronto avviene con la scansione grezza, che include anche gli elementi in collisione.
    private func subtreeUnchanged(_ side: Side, _ path: String, raw: [String: FileMeta], matcher: PathMatcher) -> Bool {
        guard let now = try? Scanner.scan(url(side, path)) else { return false }
        let prefix = matcher.key(path) + "/"
        var expected: [String: FileMeta] = [:]
        for (p, meta) in raw where matcher.key(p).hasPrefix(prefix) { expected[matcher.key(p)] = meta }
        guard expected.count == now.count else { return false }
        return now.allSatisfy { rel, meta in
            expected[matcher.key(path + "/" + rel)].map { meta.unchangedSinceScan($0) } ?? false
        }
    }

    /// Se un'operazione non va a buon fine si tiene il vecchio stato anche per il contenuto
    /// della cartella: altrimenti il prossimo giro scambierebbe una cancellazione per una creazione.
    private func affectedPaths(_ path: String, _ action: Action, scans: [Side: [String: FileMeta]]) -> [String] {
        guard case .delete(let side) = action, scans[side]![path]!.isDirectory else { return [path] }
        let prefix = path + "/"
        return [path] + scans[side]!.keys.filter { $0.hasPrefix(prefix) }
    }

    // MARK: - Operazioni sui file

    private func url(_ side: Side, _ path: String) -> URL {
        (side == .a ? rootA : rootB).appendingPathComponent(path)
    }

    /// Copia su file temporaneo e rinomina: chi osserva la destinazione non vede mai un file a metà.
    /// `stillValid` viene richiamata a copia finita, subito prima di rinominare: se il file di origine
    /// è cambiato durante la copia, o la destinazione è stata modificata nel frattempo, non si sovrascrive nulla.
    private func atomicCopy(_ source: URL, to dest: URL, stillValid: () -> Bool) throws {
        let parent = dest.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(Scanner.tempPrefix + UUID().uuidString)
        try fm.copyItem(at: source, to: tmp)
        guard stillValid() else {
            try? fm.removeItem(at: tmp)
            throw ChangedSinceScan()
        }
        if rename(tmp.path, dest.path) != 0 {
            let code = errno
            try? fm.removeItem(at: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    /// Entrambi i lati finiscono con la versione vincente al percorso originale
    /// e con la versione perdente come "copia in conflitto".
    /// Se nel frattempo qualcosa cambia, la versione perdente resta comunque salva come copia in conflitto.
    private func resolveConflict(_ path: String, winner: Side, winnerMeta: FileMeta) throws {
        let loser = winner.other
        let conflictPath = conflictCopyPath(for: path)
        try fm.moveItem(at: url(loser, path), to: url(loser, conflictPath))
        try atomicCopy(url(loser, conflictPath), to: url(winner, conflictPath)) {
            self.isUnchanged(winner, conflictPath, since: nil)
        }
        try atomicCopy(url(winner, path), to: url(loser, path)) {
            self.isUnchanged(winner, path, since: winnerMeta) && self.isUnchanged(loser, path, since: nil)
        }
    }

    private func conflictCopyPath(for path: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: Date())
        let ns = path as NSString
        let dir = ns.deletingLastPathComponent
        let ext = ns.pathExtension
        let stem = (ns.lastPathComponent as NSString).deletingPathExtension
        let label = String(localized: "copia in conflitto")
        var n = 1
        while true {
            let suffix = n == 1 ? "" : " \(n)"
            var name = "\(stem) (\(label) \(stamp)\(suffix))"
            if !ext.isEmpty { name += ".\(ext)" }
            let candidate = dir.isEmpty ? name : "\(dir)/\(name)"
            if !fm.fileExists(atPath: url(.a, candidate).path) && !fm.fileExists(atPath: url(.b, candidate).path) {
                return candidate
            }
            n += 1
        }
    }

    // MARK: - Snapshot

    /// Lo snapshot viene ricostruito da una nuova scansione invece che dedotto dal piano:
    /// se qualcosa è cambiato durante la sincronizzazione, il giro successivo se ne accorge.
    /// I percorsi in collisione restano fuori: quando ne resterà uno solo verrà unito senza cancellare nulla.
    private func rebuildSnapshot(old: Snapshot, failed: Set<String>, matcher: PathMatcher,
                                 cancellation: CancellationFlag?) throws -> Snapshot {
        let scans = matcher.match([
            .a: try Scanner.scan(rootA, cancellation: cancellation),
            .b: try Scanner.scan(rootB, cancellation: cancellation),
        ]).scans
        let scanA = scans[.a]!, scanB = scans[.b]!
        // Il percorso canonico può cambiare grafia tra un giro e l'altro: il confronto avviene per chiave.
        let failedKeys = Set(failed.map(matcher.key))
        var oldByKey: [String: SnapshotEntry] = [:]
        for (path, entry) in old { oldByKey[matcher.key(path)] = entry }
        var snapshot = Snapshot()
        for path in Set(scanA.keys).union(scanB.keys) {
            if failedKeys.contains(matcher.key(path)) {
                if let entry = oldByKey[matcher.key(path)] { snapshot[path] = entry }
                continue
            }
            switch (scanA[path], scanB[path]) {
            case let (a?, b?):
                // Se i due lati differiscono non registriamo nulla: al prossimo giro verranno confrontati da zero.
                if a.looksIdentical(to: b) { snapshot[path] = SnapshotEntry(a: a, b: b) }
            case let (a, b):
                snapshot[path] = SnapshotEntry(a: a, b: b)
            }
        }
        return snapshot
    }

    private func loadSnapshot() -> Snapshot {
        guard let data = try? Data(contentsOf: snapshotURL) else { return [:] }
        // Snapshot illeggibile = prima sincronizzazione: si uniscono i contenuti senza cancellare nulla.
        return (try? JSONDecoder().decode(Snapshot.self, from: data)) ?? [:]
    }

    /// Dimentica lo stato precedente: la prossima sincronizzazione unirà i contenuti senza cancellare nulla.
    public static func resetSnapshot(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func saveSnapshot(_ snapshot: Snapshot) throws {
        try fm.createDirectory(at: snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
    }
}
