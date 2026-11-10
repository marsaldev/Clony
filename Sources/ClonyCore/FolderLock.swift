import Foundation

/// Impedisce che due sincronizzazioni dello stesso processo lavorino contemporaneamente su cartelle
/// in comune o una dentro l'altra, ad esempio A↔Hub e B↔Hub.
///
/// Senza questo blocco una coppia potrebbe eseguire un piano basato su una scansione che l'altra
/// ha appena reso vecchia, e sovrascrivere una modifica invece di creare la copia in conflitto.
/// Le cartelle di una coppia vengono prese insieme o per niente, quindi non ci sono stalli.
final class FolderLock: @unchecked Sendable {
    static let shared = FolderLock()

    private let condition = NSCondition()
    private var held: [String] = []

    func withLock<T>(_ roots: [URL], cancellation: CancellationFlag?, _ body: () throws -> T) throws -> T {
        let keys = roots.map(Self.key)
        condition.lock()
        while held.contains(where: { h in keys.contains { Self.overlaps(h, $0) } }) {
            if cancellation?.isCancelled == true {
                condition.unlock()
                throw SyncError.cancelled
            }
            // L'attesa è a tempo per accorgersi di un'interruzione anche se nessuno libera il blocco.
            _ = condition.wait(until: Date().addingTimeInterval(0.5))
        }
        held.append(contentsOf: keys)
        condition.unlock()

        defer {
            condition.lock()
            for key in keys { if let i = held.firstIndex(of: key) { held.remove(at: i) } }
            condition.broadcast()
            condition.unlock()
        }
        return try body()
    }

    /// Nel dubbio si confronta ignorando maiuscole e normalizzazione: al peggio due coppie
    /// indipendenti si aspettano a vicenda, mai il contrario.
    private static func key(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let folded = path.precomposedStringWithCanonicalMapping.lowercased()
        return folded.hasSuffix("/") ? folded : folded + "/"
    }

    private static func overlaps(_ x: String, _ y: String) -> Bool {
        x.hasPrefix(y) || y.hasPrefix(x)
    }
}
