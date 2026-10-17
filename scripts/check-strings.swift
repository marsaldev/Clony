// Controlla che ogni testo usato nel codice sia tradotto in tutte le lingue.
// Uso: swift scripts/check-strings.swift <cartella .stringsdata> <Resources/Localization>
//
// I .stringsdata li scrive il compilatore con -emit-localized-strings (vedi build-app.sh).
// Le chiavi sono il testo italiano: it.lproj contiene solo le forme plurali, le altre
// lingue tutto. Le chiavi con un numero (%lld) vanno in Localizable.stringsdict.
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("Uso: swift check-strings.swift <stringsdata> <Localization>\n".utf8))
    exit(2)
}
let fm = FileManager.default
let stringsData = URL(fileURLWithPath: args[1])
let localization = URL(fileURLWithPath: args[2])
let sourceLanguage = "it"

var used = Set<String>()
for file in (try? fm.contentsOfDirectory(at: stringsData, includingPropertiesForKeys: nil)) ?? []
where file.pathExtension == "stringsdata" {
    guard let json = try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else { continue }
    // Un file sorgente cancellato lascia il suo .stringsdata nella cartella di build.
    if let source = json["source"] as? String, !fm.fileExists(atPath: source) { continue }
    for case let entries as [[String: Any]] in (json["tables"] as? [String: Any])?.values.map({ $0 }) ?? [] {
        used.formUnion(entries.compactMap { $0["key"] as? String })
    }
}
guard !used.isEmpty else {
    FileHandle.standardError.write(Data("Nessun testo trovato in \(stringsData.path)\n".utf8))
    exit(1)
}

func isPlural(_ key: String) -> Bool { key.contains("%lld") || key.contains("%ld") || key.contains("%d") }
func table(_ url: URL) -> Set<String> { Set((NSDictionary(contentsOf: url) as? [String: Any])?.keys.map { $0 } ?? []) }

var failed = false
let languages = ((try? fm.contentsOfDirectory(atPath: localization.path)) ?? [])
    .filter { $0.hasSuffix(".lproj") }.sorted()
for lproj in languages {
    let language = String(lproj.dropLast(".lproj".count))
    let dir = localization.appendingPathComponent(lproj)
    let strings = table(dir.appendingPathComponent("Localizable.strings"))
    let plurals = table(dir.appendingPathComponent("Localizable.stringsdict"))

    let missing = used.filter { key in
        if isPlural(key) { return !plurals.contains(key) }
        return language != sourceLanguage && !strings.contains(key)
    }.sorted()
    if !missing.isEmpty {
        failed = true
        print("\(language): \(missing.count) testi senza traduzione")
        missing.forEach { print("  \($0)") }
    }
    let unused = strings.union(plurals).subtracting(used).sorted()
    if !unused.isEmpty {
        print("\(language): \(unused.count) traduzioni non più usate (da togliere)")
        unused.forEach { print("  \($0)") }
    }
}
if failed { exit(1) }
print("Traduzioni complete: \(used.count) testi in \(languages.count) lingue")
