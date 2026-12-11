import Foundation

public enum Side: String, Codable, Sendable {
    case a, b
    public var other: Side { self == .a ? .b : .a }
}

/// Metadati di un elemento, sufficienti a capire se è cambiato dall'ultima sincronizzazione.
public struct FileMeta: Codable, Sendable {
    public var isDirectory: Bool
    public var size: Int64
    public var mtime: Double

    /// Due cartelle sono sempre "uguali": il loro mtime cambia quando cambia il contenuto,
    /// ma i figli vengono confrontati singolarmente.
    func sameAsBefore(_ old: FileMeta?) -> Bool {
        guard let old else { return false }
        if isDirectory || old.isDirectory { return isDirectory == old.isDirectory }
        return size == old.size && mtime == old.mtime
    }

    /// Verifica che un elemento non sia cambiato tra la scansione e il momento di agire. Il margine di 1 ms
    /// assorbe eventuali differenze di precisione tra la lettura in blocco della scansione e quella singola.
    func unchangedSinceScan(_ scanned: FileMeta) -> Bool {
        if isDirectory || scanned.isDirectory { return isDirectory == scanned.isDirectory }
        return size == scanned.size && abs(mtime - scanned.mtime) < 0.001
    }

    /// Confronto tra i due lati: tolleranza di 2s per filesystem con timestamp grossolani (FAT/exFAT).
    func looksIdentical(to o: FileMeta) -> Bool {
        if isDirectory || o.isDirectory { return isDirectory == o.isDirectory }
        return size == o.size && abs(mtime - o.mtime) <= 2
    }
}

public enum Scanner {
    static let ignoredNames: Set<String> = [
        ".DS_Store", ".Trashes", ".fseventsd", ".Spotlight-V100", ".TemporaryItems",
        ".DocumentRevisions-V100", "Icon\r", FolderLocation.markerName,
    ]
    static let tempPrefix = ".clony-tmp-"

    public static func isIgnored(_ name: String) -> Bool {
        ignoredNames.contains(name)
            || name.hasPrefix(tempPrefix)
            || name.hasPrefix("._")      // AppleDouble su volumi non-APFS
            || name.hasPrefix("~$")      // lock file di Office
            || name.hasPrefix(".~lock.") // lock file di LibreOffice
    }

    /// Elenca ricorsivamente il contenuto di `root`, con percorsi relativi.
    /// Qualsiasi errore di lettura interrompe la scansione: un sottoalbero illeggibile
    /// sembrerebbe "cancellato" e la cancellazione verrebbe propagata all'altro lato.
    static func scan(_ root: URL, cancellation: CancellationFlag? = nil) throws -> [String: FileMeta] {
        // realpath e non resolvingSymlinksInPath: quest'ultimo toglie il "/private" iniziale (/private/var → /var),
        // mentre l'enumeratore restituisce i percorsi reali e il confronto del prefisso fallirebbe.
        let base = realpath(root.path, nil).map { p -> URL in defer { free(p) }; return URL(fileURLWithPath: String(cString: p)) }
            ?? root.resolvingSymlinksInPath().standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        var firstError: Error?
        guard let en = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: nil, options: [],
            errorHandler: { url, error in
                if firstError == nil { firstError = SyncError.scanFailed(url.path, error.localizedDescription) }
                return false
            })
        else { throw SyncError.scanFailed(base.path, String(localized: "impossibile leggere la cartella")) }

        // Fase 1: elenco dei percorsi. Niente chiavi e niente standardizedFileURL: su SMB ognuno
        // costerebbe una richiesta di rete per elemento. Gli URL dell'enumeratore sono già normalizzati.
        var entries: [(url: URL, path: String)] = []
        for case let url as URL in en {
            if entries.count % 256 == 0, cancellation?.isCancelled == true { throw SyncError.cancelled }
            if isIgnored(url.lastPathComponent) {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { en.skipDescendants() }
                continue
            }
            let path = url.path
            guard path.hasPrefix(prefix) else { throw SyncError.scanFailed(path, String(localized: "percorso inatteso")) }
            entries.append((url, String(path.dropFirst(prefix.count))))
        }
        if let firstError { throw firstError }

        // Fase 2: dimensione e data di ogni elemento, con lstat (URL.resourceValues è decine di volte più lento,
        // soprattutto su SMB) e in parallelo, perché su rete ogni lettura è una richiesta.
        var metas = [FileMeta?](repeating: nil, count: entries.count)
        let lock = NSLock()
        var readError: Error?
        let workers = min(16, max(1, entries.count / 64))
        let queue = DispatchQueue(label: "dev.marcosalvatore.clony.scan", attributes: .concurrent)
        let group = DispatchGroup()
        let keys = Set(metaKeys)
        metas.withUnsafeMutableBufferPointer { buffer in
            let out = buffer
            for worker in 0..<workers {
                group.enter()
                queue.async {
                    defer { group.leave() }
                    var i = worker
                    while i < entries.count {
                        if cancellation?.isCancelled == true {
                            lock.lock(); if readError == nil { readError = SyncError.cancelled }; lock.unlock()
                            return
                        }
                        lock.lock(); let failed = readError != nil; lock.unlock()
                        if failed { return }
                        do {
                            out[i] = try readMeta(entries[i].url, keys: keys)
                        } catch {
                            lock.lock(); if readError == nil { readError = error }; lock.unlock()
                            return
                        }
                        i += workers
                    }
                }
            }
            group.wait()
        }
        if let readError { throw readError }

        var result: [String: FileMeta] = [:]
        result.reserveCapacity(entries.count)
        for (i, entry) in entries.enumerated() { result[entry.path] = metas[i] }
        return result
    }

    /// Come `meta(_:)` ma con lstat. Il mtime è calcolato rispetto al 2001, come fa Foundation,
    /// così coincide al bit con quello degli snapshot già salvati.
    private static func readMeta(_ url: URL, keys: Set<URLResourceKey>) throws -> FileMeta {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else {
            return meta(try url.resourceValues(forKeys: keys))
        }
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let seconds = Double(Int64(st.st_mtimespec.tv_sec) - 978_307_200) + Double(st.st_mtimespec.tv_nsec) / 1e9
        return FileMeta(
            isDirectory: isDir,
            size: isDir ? 0 : Int64(st.st_size),
            mtime: Date(timeIntervalSinceReferenceDate: seconds).timeIntervalSince1970)
    }

    static let metaKeys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]

    private static func meta(_ values: URLResourceValues) -> FileMeta {
        let isDir = values.isDirectory ?? false
        return FileMeta(
            isDirectory: isDir,
            size: isDir ? 0 : Int64(values.fileSize ?? 0),
            mtime: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
    }

    /// Stato attuale di un singolo elemento, letto senza cache e con gli stessi criteri della scansione.
    /// `.missing` se non esiste, `.unreadable` se non si riesce a leggerlo.
    enum Current { case present(FileMeta), missing, unreadable }

    static func current(_ url: URL) -> Current {
        var url = url
        url.removeAllCachedResourceValues()
        do {
            return .present(meta(try url.resourceValues(forKeys: Set(metaKeys))))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return .missing
        } catch {
            return .unreadable
        }
    }

    static func filesEqual(_ x: URL, _ y: URL) -> Bool {
        guard let hx = try? FileHandle(forReadingFrom: x), let hy = try? FileHandle(forReadingFrom: y) else { return false }
        defer { try? hx.close(); try? hy.close() }
        while true {
            let dx = (try? hx.read(upToCount: 1 << 20)) ?? nil
            let dy = (try? hy.read(upToCount: 1 << 20)) ?? nil
            if dx != dy { return false }
            if dx == nil || dx!.isEmpty { return true }
        }
    }
}
