import ClonyCore
import Foundation

let usage = """
    Uso: clony-cli <cartellaA> <cartellaB> --state <file.json> [--dry-run] [--force]

      --state    file dove salvare lo stato dell'ultima sincronizzazione (obbligatorio)
      --dry-run  mostra cosa verrebbe fatto senza toccare nulla
      --resolve  restore|delete: applica la scelta a tutte le eliminazioni in attesa (volumi senza Cestino)
      --force    procede anche se verrebbero cancellati molti file
    """

var args = Array(CommandLine.arguments.dropFirst())
var statePath: String?
if let i = args.firstIndex(of: "--state"), i + 1 < args.count {
    statePath = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
var resolveChoice: Resolution?
if let i = args.firstIndex(of: "--resolve"), i + 1 < args.count {
    resolveChoice = args[i + 1] == "restore" ? .restore : args[i + 1] == "delete" ? .deletePermanently : nil
    args.removeSubrange(i...(i + 1))
}
let options = SyncOptions(allowMassDeletion: args.contains("--force"), dryRun: args.contains("--dry-run"))
let folders = args.filter { !$0.hasPrefix("--") }

guard folders.count == 2, let statePath else {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}

let engine = SyncEngine(
    rootA: URL(fileURLWithPath: folders[0]).standardizedFileURL,
    rootB: URL(fileURLWithPath: folders[1]).standardizedFileURL,
    snapshotURL: URL(fileURLWithPath: statePath))

do {
    var report = try engine.run(options: options)
    if let resolveChoice, !report.pendingDecisions.isEmpty {
        let errors = try engine.resolve(report.pendingDecisions.map { (decision: $0, resolution: resolveChoice) })
        errors.forEach { FileHandle.standardError.write(Data("errore: \($0)\n".utf8)) }
        report = try engine.run(options: options)
    }
    report.log.forEach { print($0) }
    report.pendingDecisions.forEach { print("da decidere (resta su \($0.remainsOn == .a ? "A" : "B")): \($0.path)") }
    report.errors.forEach { FileHandle.standardError.write(Data("errore: \($0)\n".utf8)) }
    print(options.dryRun ? "(simulazione) \(report.log.count) operazioni" : report.summary)
    exit(report.errors.isEmpty ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data("errore: \(error.localizedDescription)\n".utf8))
    exit(1)
}
