import AppKit
import Foundation

/// Lingue in cui è tradotta Clony. Il codice coincide con la cartella `<codice>.lproj` in
/// Resources/Localization. Senza una scelta esplicita vale la lingua di sistema; se non è tra
/// queste, macOS usa l'inglese (`CFBundleDevelopmentRegion`).
enum AppLanguage {
    /// Ogni lingua è scritta nella lingua stessa, come nei menu di sistema.
    static let supported: [(code: String, name: String)] = [
        ("it", "Italiano"),
        ("en", "English"),
        ("fr", "Français"),
        ("es", "Español"),
        ("de", "Deutsch"),
    ]

    private static let key = "AppleLanguages"

    /// Lingua scelta solo per Clony, "" se segue il sistema. È la stessa preferenza che macOS
    /// imposta da Impostazioni di Sistema › Lingua e Regione › Applicazioni, e vale dal
    /// prossimo avvio.
    static var override: String {
        get {
            // Solo il dominio dell'app: `UserDefaults.standard` restituirebbe anche le lingue di sistema.
            let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
            guard let first = (domain?[key] as? [String])?.first else { return "" }
            // Impostazioni di Sistema può salvare anche la regione (es. "fr-IT").
            let code = Locale.Language(identifier: first).languageCode?.identifier ?? first
            return supported.contains { $0.code == code } ? code : ""
        }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set([newValue], forKey: key)
            }
        }
    }

    /// Riapre Clony appena questo processo è terminato, per applicare la nuova lingua.
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open -n \"$0\"",
            Bundle.main.bundlePath,
        ]
        try? task.run()
        NSApp.terminate(nil)
    }
}
