import Foundation

/// Abbina i percorsi dei due lati quando almeno uno dei due volumi non distingue maiuscole e minuscole
/// (APFS/HFS+ standard, exFAT, condivisioni SMB).
///
/// Senza questo abbinamento, `foto.JPG` su un lato e `foto.jpg` sull'altro sembrerebbero due file
/// diversi: ciascuno verrebbe copiato sull'altro lato e, dove i due nomi coincidono, uno sovrascriverebbe
/// l'altro a ogni giro, all'infinito.
///
/// Ogni elemento riceve un percorso "canonico" valido su entrambi i lati: i nomi vengono presi dal lato
/// che distingue le maiuscole (dove il nome esatto conta), mentre sull'altro lato qualunque grafia
/// raggiunge lo stesso file.
struct PathMatcher {
    /// Falso se entrambi i volumi distinguono maiuscole e minuscole: i percorsi vengono confrontati così come sono.
    let folds: Bool
    /// Il lato da cui prendere i nomi quando le grafie differiscono.
    let authoritative: Side

    init(caseSensitiveA: Bool, caseSensitiveB: Bool) {
        folds = !(caseSensitiveA && caseSensitiveB)
        authoritative = caseSensitiveB && !caseSensitiveA ? .b : .a
    }

    init(rootA: URL, rootB: URL) {
        self.init(caseSensitiveA: Self.isCaseSensitive(rootA), caseSensitiveB: Self.isCaseSensitive(rootB))
    }

    /// Nel dubbio il volume viene considerato insensibile: al peggio due file che differiscono solo per
    /// maiuscole vengono segnalati e ignorati, mai sovrascritti l'uno con l'altro.
    static func isCaseSensitive(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
    }

    /// Chiave di confronto: due percorsi con la stessa chiave indicano lo stesso elemento.
    /// I volumi insensibili alle maiuscole lo sono anche alla normalizzazione Unicode (é composta o scomposta).
    func key(_ path: String) -> String {
        folds ? path.precomposedStringWithCanonicalMapping.lowercased() : path
    }

    struct Result {
        /// Scansioni dei due lati con le chiavi sostituite dai percorsi canonici.
        var scans: [Side: [String: FileMeta]]
        /// Percorsi canonici, per chiave.
        var canonical: [String: String]
        /// Gruppi di percorsi dello stesso lato che sull'altro coinciderebbero: vengono ignorati,
        /// insieme al loro contenuto, finché non ne resta uno solo.
        var collisions: [(Side, [String])]
    }

    func match(_ raw: [Side: [String: FileMeta]]) -> Result {
        guard folds else {
            let all = Set(raw[.a]!.keys).union(raw[.b]!.keys)
            return Result(scans: raw, canonical: Dictionary(uniqueKeysWithValues: all.map { ($0, $0) }), collisions: [])
        }

        var byKey: [Side: [String: [String]]] = [.a: [:], .b: [:]]
        for side in [Side.a, .b] {
            for path in raw[side]!.keys { byKey[side]![key(path), default: []].append(path) }
        }

        var collisions: [(Side, [String])] = []
        var skipped = Set<String>()
        for side in [Side.a, .b] {
            for (k, paths) in byKey[side]! where paths.count > 1 {
                skipped.insert(k)
                collisions.append((side, paths.sorted()))
            }
        }
        collisions.sort { $0.1[0] < $1.1[0] }

        let other = authoritative.other
        var canonical: [String: String] = [:]
        var scans: [Side: [String: FileMeta]] = [.a: [:], .b: [:]]
        // L'ordinamento garantisce che una cartella venga elaborata prima del proprio contenuto.
        for k in Set(byKey[.a]!.keys).union(byKey[.b]!.keys).sorted() {
            let parentKey = (k as NSString).deletingLastPathComponent
            if skipped.contains(k) || skipped.contains(parentKey) {
                skipped.insert(k)
                continue
            }
            guard let chosen = byKey[authoritative]![k]?.first ?? byKey[other]![k]?.first else { continue }
            let name = (chosen as NSString).lastPathComponent
            let parent = parentKey.isEmpty ? "" : canonical[parentKey] ?? (chosen as NSString).deletingLastPathComponent
            let path = parent.isEmpty ? name : parent + "/" + name
            canonical[k] = path
            for side in [Side.a, .b] {
                if let p = byKey[side]![k]?.first { scans[side]![path] = raw[side]![p] }
            }
        }
        return Result(scans: scans, canonical: canonical, collisions: collisions)
    }

    /// Riporta lo snapshot sui percorsi canonici. Se due voci finiscono sulla stessa chiave non se ne
    /// tiene nessuna: senza uno stato certo l'elemento viene unito senza cancellare nulla.
    func rekey(_ snapshot: Snapshot, canonical: [String: String]) -> Snapshot {
        guard folds else { return snapshot }
        var grouped: [String: [SnapshotEntry]] = [:]
        for (path, entry) in snapshot { grouped[key(path), default: []].append(entry) }
        var result = Snapshot()
        for (k, entries) in grouped where entries.count == 1 {
            if let path = canonical[k] { result[path] = entries[0] }
        }
        return result
    }
}
