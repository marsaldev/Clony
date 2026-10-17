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
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        var firstError: Error?
        guard let en = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: keys, options: [],
            errorHandler: { url, error in
                if firstError == nil { firstError = SyncError.scanFailed(url.path, error.localizedDescription) }
                return false
            })
        else { throw SyncError.scanFailed(base.path, String(localized: "impossibile leggere la cartella")) }

        var result: [String: FileMeta] = [:]
        for case let url as URL in en {
            if result.count % 256 == 0, cancellation?.isCancelled == true { throw SyncError.cancelled }
            let name = url.lastPathComponent
            let values = try url.resourceValues(forKeys: Set(keys))
            let isDir = values.isDirectory ?? false
            if isIgnored(name) {
                if isDir { en.skipDescendants() }
                continue
            }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { throw SyncError.scanFailed(path, String(localized: "percorso inatteso")) }
            result[String(path.dropFirst(prefix.count))] = FileMeta(
                isDirectory: isDir,
                size: isDir ? 0 : Int64(values.fileSize ?? 0),
                mtime: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        if let firstError { throw firstError }
        return result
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
