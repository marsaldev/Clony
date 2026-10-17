import Foundation

/// Il volume (disco esterno o share di rete) su cui si trova una cartella.
public struct VolumeInfo: Codable, Equatable, Sendable {
    public var name: String
    /// UUID del filesystem: stabile per i dischi locali, assente (o inaffidabile) per le share di rete.
    public var uuid: String?
    public var mountPath: String
    /// Percorso della cartella all'interno del volume.
    public var relativePath: String
    public var isNetwork: Bool
    /// Indirizzo per rimontare una share di rete, es. smb://utente@nas.local/Foto
    public var remountURL: URL?
}

public enum FolderAvailability: Equatable, Sendable {
    case available(URL)
    /// Il disco o la share non è collegato.
    case volumeNotMounted
    /// Il volume c'è ma la cartella no (spostata, rinominata o cancellata).
    case folderMissing(URL)
    /// Al percorso c'è una cartella, ma non è quella che conosciamo (manca il file marcatore).
    case notRecognized(URL)

    public var url: URL? {
        if case .available(let url) = self { return url }
        return nil
    }
}

/// Dove si trova una cartella sincronizzata, in modo da ritrovarla anche se il disco
/// viene rimontato con un altro nome (es. "/Volumes/Backup 1") e da non confonderla
/// con un punto di montaggio vuoto rimasto dopo una disconnessione brusca.
public struct FolderLocation: Codable, Equatable, Sendable {
    public var path: String
    /// nil se la cartella è sul disco di avvio.
    public var volume: VolumeInfo?
    /// Se nella cartella è presente il file marcatore `.clony`.
    public var usesMarker: Bool

    public static let markerName = ".clony"

    public init(path: String, volume: VolumeInfo?, usesMarker: Bool) {
        self.path = path
        self.volume = volume
        self.usesMarker = usesMarker
    }

    private static let volumeKeys: [URLResourceKey] = [
        .volumeURLKey, .volumeUUIDStringKey, .volumeNameKey, .volumeIsLocalKey,
        .volumeIsRootFileSystemKey, .volumeURLForRemountingKey,
    ]

    /// Registra la posizione di una cartella appena scelta e ci crea il marcatore.
    public static func capture(_ url: URL) -> FolderLocation {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        var location = FolderLocation(path: resolved.path, volume: volumeInfo(for: resolved), usesMarker: false)
        location.usesMarker = writeMarker(in: resolved)
        return location
    }

    public static func volumeInfo(for url: URL) -> VolumeInfo? {
        guard let values = try? url.resourceValues(forKeys: Set(volumeKeys)),
              let volumeURL = values.volume,
              values.volumeIsRootFileSystem != true
        else { return nil }
        let isNetwork = values.volumeIsLocal == false
        let mountPath = volumeURL.standardizedFileURL.path
        var relative = String(url.path.dropFirst(mountPath.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return VolumeInfo(
            name: values.volumeName ?? volumeURL.lastPathComponent,
            uuid: isNetwork ? nil : values.volumeUUIDString,
            mountPath: mountPath,
            relativePath: relative,
            isNetwork: isNetwork,
            remountURL: values.volumeURLForRemounting)
    }

    @discardableResult
    public static func writeMarker(in folder: URL) -> Bool {
        let marker = folder.appendingPathComponent(markerName)
        if FileManager.default.fileExists(atPath: marker.path) { return true }
        let text = String(localized: "Questa cartella è sincronizzata da Clony. Non cancellare questo file.") + "\n"
        return (try? Data(text.utf8).write(to: marker)) != nil
    }

    /// Controlla se la cartella è raggiungibile adesso. Può essere lenta su share di rete
    /// non più raggiungibili: non chiamarla dal main thread.
    public func resolve() -> FolderAvailability {
        var root = URL(fileURLWithPath: path)
        if let volume {
            guard let mount = Self.findMounted(volume) else { return .volumeNotMounted }
            root = volume.relativePath.isEmpty ? mount : mount.appendingPathComponent(volume.relativePath)
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return .folderMissing(root)
        }
        if usesMarker && !FileManager.default.fileExists(atPath: root.appendingPathComponent(Self.markerName).path) {
            return .notRecognized(root)
        }
        return .available(root)
    }

    private static func findMounted(_ volume: VolumeInfo) -> URL? {
        let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: volumeKeys, options: [.skipHiddenVolumes]) ?? []
        for url in mounted {
            guard let values = try? url.resourceValues(forKeys: Set(volumeKeys)) else { continue }
            if let uuid = volume.uuid {
                if values.volumeUUIDString == uuid { return url }
            } else if let expected = volume.remountURL, let actual = values.volumeURLForRemounting {
                if sameShare(expected, actual) { return url }
            } else if url.standardizedFileURL.path == volume.mountPath {
                return url
            }
        }
        return nil
    }

    /// Stessa share se coincidono host e percorso; l'utente con cui è montata può cambiare.
    private static func sameShare(_ x: URL, _ y: URL) -> Bool {
        x.scheme?.lowercased() == y.scheme?.lowercased()
            && x.host?.lowercased() == y.host?.lowercased()
            && x.path.lowercased() == y.path.lowercased()
    }
}

/// Permette di interrompere una sincronizzazione in corso, ad esempio quando un disco sta per essere espulso.
public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public var isCancelled: Bool { lock.withLock { cancelled } }
    public func cancel() { lock.withLock { cancelled = true } }
}
