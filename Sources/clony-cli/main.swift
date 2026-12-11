import ClonyCore
import Foundation

let usage = """
    Uso: clony-cli <cartellaA> <cartellaB> --state <file.json> [--dry-run] [--force]

      --state    file dove salvare lo stato dell'ultima sincronizzazione (obbligatorio)
      --dry-run  mostra cosa verrebbe fatto senza toccare nulla
      --resolve  restore|delete|keep-a|keep-b: applica la scelta alle eliminazioni (restore|delete) o ai conflitti (keep-a|keep-b) in attesa
      --ask-conflicts  non risolve da solo i file modificati su entrambi i lati: li elenca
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
    resolveChoice = ["restore": .restore, "delete": .deletePermanently, "keep-a": .keep(.a), "keep-b": .keep(.b)][args[i + 1]]
    args.removeSubrange(i...(i + 1))
}
let options = SyncOptions(allowMassDeletion: args.contains("--force"), dryRun: args.contains("--dry-run"),
                          askOnConflict: args.contains("--ask-conflicts"))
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
        let errors = try engine.resolve(report.pendingDecisions.compactMap { d in
            switch (d.kind, resolveChoice) {
            case (.deletion, .restore), (.deletion, .deletePermanently), (.conflict, .keep): return (decision: d, resolution: resolveChoice)
            default: return nil
            }
        })
        errors.forEach { FileHandle.standardError.write(Data("errore: \($0)\n".utf8)) }
        report = try engine.run(options: options)
    }
    report.log.forEach { print($0) }
    for d in report.pendingDecisions {
        switch d.kind {
        case .deletion(let side): print("da decidere (resta su \(side == .a ? "A" : "B")): \(d.path)")
        case .conflict(let side): print("conflitto (più recente \(side == .a ? "A" : "B")): \(d.path)")
        }
    }
    report.errors.forEach { FileHandle.standardError.write(Data("errore: \($0)\n".utf8)) }
    print(options.dryRun ? "(simulazione) \(report.log.count) operazioni" : report.summary)
    exit(report.errors.isEmpty ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data("errore: \(error.localizedDescription)\n".utf8))
    exit(1)
}
