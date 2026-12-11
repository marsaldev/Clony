import AppKit
import ClonyCore
import Foundation
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var pairs: [SyncPair] = []
    @Published private(set) var states: [UUID: PairState] = [:]
    @Published private(set) var activity: [ActivityEntry] = []
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var selection: SidebarItem?
    @Published var isAddingPair = false
    @Published var periodicMinutes: Int {
        didSet {
            UserDefaults.standard.set(periodicMinutes, forKey: "periodicMinutes")
            startTimer()
        }
    }
    /// Con la scelta attiva i file modificati su entrambi i lati aspettano una decisione invece di essere risolti da soli.
    @Published var askOnConflict = UserDefaults.standard.bool(forKey: "askOnConflict") {
        didSet { UserDefaults.standard.set(askOnConflict, forKey: "askOnConflict") }
    }
    /// Codice della lingua scelta in Impostazioni, "" per quella di sistema.
    @Published var language = AppLanguage.override {
        didSet { AppLanguage.override = language }
    }
    /// La lingua cambia solo al riavvio: finché la scelta è diversa da quella con cui
    /// Clony è partita, le Impostazioni propongono di riavviare.
    let launchLanguage = AppLanguage.override

    /// Attesa dopo l'ultima modifica prima di sincronizzare, per non partire mentre un file è ancora in scrittura.
    private let debounceDelay: TimeInterval = 2
    private let maxActivityEntries = 300
    private let maxDetailLines = 300

    private var watchers: [UUID: FolderWatcher] = [:]
    private var watchedPaths: [UUID: [String]] = [:]
    private var pendingSyncs: [UUID: DispatchWorkItem] = [:]
    private var rerunRequested: Set<UUID> = []
    /// Ripetizioni consecutive dovute a file cambiati durante la sincronizzazione, con un tetto
    /// per non girare all'infinito se un file continua a cambiare.
    private var skipReruns: [UUID: Int] = [:]
    private var cancellations: [UUID: CancellationFlag] = [:]
    /// Una coda per coppia: una share di rete che non risponde non deve bloccare le altre.
    private var queues: [UUID: DispatchQueue] = [:]
    private var timer: Timer?
    private var volumeObservers: [NSObjectProtocol] = []
    private var volumesChangedWork: DispatchWorkItem?

    var isSyncingAny: Bool { states.values.contains(where: \.isBusy) }
    var needsAttention: Bool { states.values.contains(where: \.needsAttention) }

    init() {
        let minutes = UserDefaults.standard.integer(forKey: "periodicMinutes")
        periodicMinutes = minutes > 0 ? minutes : 5
        pairs = Storage.load([SyncPair].self, from: "pairs.json") ?? []
        savePairs() // salva subito nel formato attuale le coppie migrate dalla versione precedente
        activity = Storage.load([ActivityEntry].self, from: "activity.json") ?? []
        for pair in pairs { states[pair.id] = PairState() }
        selection = pairs.first.map { .pair($0.id) }
        observeVolumes()
        startTimer()
        checkAll()
    }

    func pair(_ id: UUID) -> SyncPair? { pairs.first { $0.id == id } }
    func state(_ id: UUID) -> PairState { states[id] ?? PairState() }

    // MARK: - Gestione coppie

    enum PairError: LocalizedError {
        case duplicate
        var errorDescription: String? { String(localized: "Queste due cartelle sono già sincronizzate tra loro.") }
    }

    func validateNewPair(_ a: URL, _ b: URL) throws {
        try SyncEngine.validateRoots(a, b)
        let paths = Set([a, b].map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        if pairs.contains(where: { Set([$0.a.path, $0.b.path]) == paths }) { throw PairError.duplicate }
    }

    func addPair(a: URL, b: URL, name: String) throws {
        try validateNewPair(a, b)
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let pair = SyncPair(a: .capture(a), b: .capture(b), customName: trimmed.isEmpty ? nil : trimmed)
        pairs.append(pair)
        states[pair.id] = PairState()
        savePairs()
        selection = .pair(pair.id)
        log(pair, String(localized: "Coppia aggiunta: il contenuto delle due cartelle verrà unito"))
        sync(pair.id)
    }

    func removePair(_ id: UUID) {
        guard let pair = pair(id) else { return }
        pendingSyncs.removeValue(forKey: id)?.cancel()
        cancellations[id]?.cancel()
        stopWatching(id)
        pairs.removeAll { $0.id == id }
        states.removeValue(forKey: id)
        activity.removeAll { $0.pairID == id }
        saveActivity()
        savePairs()
        SyncEngine.resetSnapshot(at: Storage.snapshotURL(for: id))
        if selection == .pair(id) { selection = pairs.first.map { .pair($0.id) } }

        // Il marcatore resta se la cartella è usata anche da un'altra coppia.
        let stillUsed = Set(pairs.flatMap { [$0.a.path, $0.b.path] })
        let locations = [pair.a, pair.b].filter { !stillUsed.contains($0.path) }
        queue(for: id).async {
            for location in locations {
                if let url = location.resolve().url {
                    try? FileManager.default.removeItem(at: url.appendingPathComponent(FolderLocation.markerName))
                }
            }
        }
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = pairs.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        pairs[i].customName = trimmed.isEmpty ? nil : trimmed
        savePairs()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let i = pairs.firstIndex(where: { $0.id == id }) else { return }
        pairs[i].enabled = enabled
        savePairs()
        if enabled { sync(id) } else { stopWatching(id) }
    }

    /// La cartella è stata spostata: l'utente indica la nuova posizione.
    func relocate(_ id: UUID, side: Side) {
        guard let pair = pair(id) else { return }
        let sideName = side == .a ? "A" : "B"
        let folderName = pair.location(side).folderName
        guard let url = chooseFolder(message: String(localized: "Dove si trova ora la cartella \(sideName) («\(folderName)»)?"))
        else { return }
        let other = state(id).sides[side.other]?.url ?? URL(fileURLWithPath: pair.location(side.other).path)
        do {
            try SyncEngine.validateRoots(side == .a ? url : other, side == .a ? other : url)
        } catch SyncError.rootMissing {
            // L'altra cartella può essere temporaneamente non disponibile: va bene lo stesso.
        } catch {
            showAlert(String(localized: "Cartella non valida"), error.localizedDescription)
            return
        }
        let chosenName = url.lastPathComponent
        guard confirmMerge(String(localized: "Usare «\(chosenName)» come cartella \(sideName)?")) else { return }
        guard let i = pairs.firstIndex(where: { $0.id == id }) else { return }
        if side == .a { pairs[i].a = .capture(url) } else { pairs[i].b = .capture(url) }
        savePairs()
        SyncEngine.resetSnapshot(at: Storage.snapshotURL(for: id))
        let newPath = url.path
        log(pairs[i], String(localized: "Cartella \(sideName) spostata in \(newPath)"))
        sync(id)
    }

    /// La cartella c'è ma manca il marcatore: l'utente conferma che è quella giusta.
    func trustFolder(_ id: UUID, side: Side) {
        guard let pair = pair(id), case .notRecognized(let url) = state(id).sides[side] else { return }
        let folderName = url.lastPathComponent
        guard confirmMerge(String(localized: "Usare la cartella «\(folderName)» così com'è?")) else { return }
        guard FolderLocation.writeMarker(in: url) else {
            showAlert(String(localized: "Impossibile scrivere nella cartella"), url.path)
            return
        }
        SyncEngine.resetSnapshot(at: Storage.snapshotURL(for: id))
        let sideName = Presentation.sideLetter(side)
        log(pair, String(localized: "Cartella \(sideName) confermata"))
        sync(id)
    }

    /// Applica le scelte a un gruppo di casi in attesa, poi risincronizza.
    func resolve(_ id: UUID, _ choices: [(decision: PendingDecision, resolution: Resolution)]) {
        guard let pair = pair(id), !choices.isEmpty,
              let rootA = state(id).sides[.a]?.url, let rootB = state(id).sides[.b]?.url else { return }
        let decisions = choices.map(\.decision)
        let permanent = choices.filter { if case .deletePermanently = $0.resolution { return true } else { return false } }.count
        if permanent > 0 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Eliminare definitivamente \(permanent) elementi?")
            alert.informativeText = String(localized: "Non finiranno nel Cestino e non si potranno recuperare.")
            alert.addButton(withTitle: String(localized: "Elimina definitivamente"))
            alert.addButton(withTitle: String(localized: "Annulla"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let snapshotURL = Storage.snapshotURL(for: id)
        queue(for: id).async { [weak self] in
            let engine = SyncEngine(rootA: rootA, rootB: rootB, snapshotURL: snapshotURL)
            let errors = (try? engine.resolve(choices)) ?? [String(localized: "Operazione non riuscita")]
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let restored = choices.filter { if case .restore = $0.resolution { return true } else { return false } }.count
                    let kept = choices.filter { if case .keep = $0.resolution { return true } else { return false } }.count
                    var messages: [String] = []
                    if restored > 0 { messages.append(String(localized: "\(restored) elementi ricopiati sull'altro lato")) }
                    if permanent > 0 { messages.append(String(localized: "\(permanent) elementi eliminati definitivamente")) }
                    if kept > 0 { messages.append(String(localized: "\(kept) conflitti risolti")) }
                    self.log(pair, messages.joined(separator: ", "), kind: errors.isEmpty ? .info : .error, details: errors)
                    self.states[id]?.decisions.removeAll { d in decisions.contains(d) }
                    self.sync(id)
                }
            }
        }
    }

    /// Prova a montare la share di rete (Finder chiede le credenziali se non sono nel portachiavi).
    func connect(_ id: UUID, side: Side) {
        guard let url = pair(id)?.location(side).volume?.remountURL else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ id: UUID, side: Side) {
        guard let url = state(id).sides[side]?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Sincronizzazione

    func syncAll() {
        for pair in pairs where pair.enabled { sync(pair.id) }
    }

    /// Verifica tutte le coppie: sincronizza quelle attive, controlla solo la disponibilità di quelle in pausa.
    /// Con `networkMinAge` le coppie su una share di rete già monitorate e sincronizzate da meno
    /// di quel tempo vengono saltate: scansionare una NAS è lento e le modifiche locali
    /// arrivano comunque da FSEvents.
    private func checkAll(networkMinAge: TimeInterval = 0) {
        for pair in pairs {
            if !pair.enabled { run(pair.id, force: false, checkOnly: true); continue }
            if networkMinAge > 0, isNetwork(pair), watchedPaths[pair.id] != nil,
               let last = pair.lastSync, Date().timeIntervalSince(last) < networkMinAge { continue }
            sync(pair.id, quiet: true)
        }
    }

    private func isNetwork(_ pair: SyncPair) -> Bool {
        pair.a.volume?.isNetwork == true || pair.b.volume?.isNetwork == true
    }

    func sync(_ id: UUID, force: Bool = false, quiet: Bool = false) {
        run(id, force: force, checkOnly: false, quiet: quiet)
    }

    private func scheduleSync(_ id: UUID) {
        pendingSyncs[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.sync(id) }
        }
        pendingSyncs[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceDelay, execute: work)
    }

    private func run(_ id: UUID, force: Bool, checkOnly: Bool, quiet: Bool = false) {
        guard let pair = pair(id) else { return }
        if states[id]?.phase == .syncing {
            if !checkOnly { rerunRequested.insert(id) }
            return
        }
        states[id, default: PairState()].phase = .syncing
        // Il controllo silenzioso vale solo dopo la prima verifica, quando lo stato dei lati è già noto.
        states[id]?.quiet = quiet && !(states[id]?.sides.isEmpty ?? true)

        let flag = CancellationFlag()
        cancellations[id] = flag
        let snapshotURL = Storage.snapshotURL(for: id)
        let options = SyncOptions(allowMassDeletion: force, askOnConflict: askOnConflict, onPlanned: { [weak self] count in
            guard count > 0 else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.states[id]?.quiet = false } }
        })

        queue(for: id).async { [weak self] in
            var sides: [Side: FolderAvailability] = [.a: pair.a.resolve(), .b: pair.b.resolve()]
            var result: Result<SyncReport, Error>?
            if !checkOnly, let rootA = sides[.a]?.url, let rootB = sides[.b]?.url {
                let engine = SyncEngine(rootA: rootA, rootB: rootB, snapshotURL: snapshotURL)
                result = Result { try engine.run(options: options, cancellation: flag) }
                // Se qualcosa è andato storto, il disco potrebbe essere sparito durante la sincronizzazione.
                let hadProblems: Bool
                switch result {
                case .success(let report): hadProblems = !report.errors.isEmpty
                default: hadProblems = true
                }
                if hadProblems { sides = [.a: pair.a.resolve(), .b: pair.b.resolve()] }
            }
            let finalSides = sides, finalResult = result
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(id, sides: finalSides, result: finalResult) }
            }
        }
    }

    private func finish(_ id: UUID, sides: [Side: FolderAvailability], result: Result<SyncReport, Error>?) {
        cancellations[id] = nil
        guard let index = pairs.firstIndex(where: { $0.id == id }) else { return }
        var state = states[id] ?? PairState()
        let previous = state.sides
        state.sides = sides
        state.quiet = false
        logAvailabilityChanges(pairs[index], from: previous, to: sides)

        if !state.bothAvailable {
            state.phase = .waiting
            if case .success(let report) = result, report.totalChanges > 0 {
                log(pairs[index], String(localized: "Sincronizzazione interrotta dopo \(report.totalChanges) operazioni"),
                    kind: .warning, details: report.log)
            }
        } else if let result {
            switch result {
            case .success(let report):
                pairs[index].lastSync = Date()
                pairs[index].lastSummary = report.summary
                pairs[index].trackedItems = report.trackedItems
                savePairs()
                state.phase = report.errors.first.map { .error($0) } ?? .idle
                let known = Set(state.decisions.map(\.path))
                state.decisions = report.pendingDecisions
                // Si segnala solo ciò che è nuovo: l'elenco resta uguale a ogni giro finché l'utente non sceglie.
                let fresh = report.pendingDecisions.filter { !known.contains($0.path) }
                let freshDeletions = fresh.filter { if case .deletion = $0.kind { return true } else { return false } }
                let freshConflicts = fresh.filter { if case .conflict = $0.kind { return true } else { return false } }
                if !freshDeletions.isEmpty {
                    log(pairs[index], String(localized: "\(freshDeletions.count) elementi da decidere: cancellati su un lato, ma il volume non ha il Cestino"),
                        kind: .warning, details: freshDeletions.map(\.path))
                }
                if !freshConflicts.isEmpty {
                    log(pairs[index], String(localized: "\(freshConflicts.count) conflitti da decidere: file modificati su entrambi i lati"),
                        kind: .warning, details: freshConflicts.map(\.path))
                }
                if report.skipped == 0 {
                    skipReruns[id] = nil
                } else if skipReruns[id, default: 0] < 3 {
                    skipReruns[id, default: 0] += 1
                    rerunRequested.insert(id)
                }
                if report.totalChanges > 0 {
                    log(pairs[index], report.summary, details: report.log)
                }
                if !report.errors.isEmpty {
                    log(pairs[index], String(localized: "\(report.errors.count) operazioni non riuscite"), kind: .error, details: report.errors)
                }
            case .failure(SyncError.massDeletion(let count)):
                if state.phase != .needsConfirmation(count) {
                    log(pairs[index], String(localized: "In attesa di conferma: \(count) elementi da spostare nel Cestino"), kind: .warning)
                }
                state.phase = .needsConfirmation(count)
            case .failure(SyncError.cancelled):
                state.phase = .idle
                log(pairs[index], String(localized: "Sincronizzazione interrotta"), kind: .warning)
            case .failure(let error):
                state.phase = .error(error.localizedDescription)
                log(pairs[index], error.localizedDescription, kind: .error)
            }
        } else {
            state.phase = .idle
        }

        states[id] = state
        updateWatcher(for: pairs[index], state: state)
        if rerunRequested.remove(id) != nil { scheduleSync(id) }
    }

    private func logAvailabilityChanges(_ pair: SyncPair, from old: [Side: FolderAvailability], to new: [Side: FolderAvailability]) {
        for side in [Side.a, .b] {
            guard let now = new[side], old[side] != now else { continue }
            let location = pair.location(side)
            let label = Presentation.placeName(location, side: side)
            switch now {
            case .available:
                // Al primo controllo dopo l'avvio non c'è nulla da segnalare.
                if old[side] != nil { log(pair, String(localized: "\(label): di nuovo disponibile")) }
            case .volumeNotMounted:
                if old[side] != nil {
                    let message = location.volume?.isNetwork == true
                        ? String(localized: "\(label): non raggiungibile, sincronizzazione sospesa")
                        : String(localized: "\(label): scollegato, sincronizzazione sospesa")
                    log(pair, message, kind: .warning)
                }
            case .folderMissing(let url):
                let sideName = Presentation.sideLetter(side), path = url.path
                log(pair, String(localized: "Cartella \(sideName) non trovata in \(path)"), kind: .error)
            case .notRecognized(let url):
                let path = url.path
                log(pair, String(localized: "La cartella in \(path) non è quella sincronizzata finora"), kind: .error)
            }
        }
    }

    // MARK: - Osservazione di cartelle e volumi

    private func queue(for id: UUID) -> DispatchQueue {
        if let queue = queues[id] { return queue }
        let queue = DispatchQueue(label: "dev.marcosalvatore.clony.sync.\(id.uuidString)", qos: .utility)
        queues[id] = queue
        return queue
    }

    /// Le cartelle vengono osservate solo quando entrambe sono disponibili; per il resto
    /// ci si affida alle notifiche di mount/unmount e al controllo periodico.
    private func updateWatcher(for pair: SyncPair, state: PairState) {
        guard pair.enabled, let a = state.sides[.a]?.url, let b = state.sides[.b]?.url else {
            stopWatching(pair.id)
            return
        }
        let paths = [a.path, b.path]
        if watchedPaths[pair.id] == paths { return }
        let id = pair.id
        watchers[id] = FolderWatcher(paths: paths) { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.scheduleSync(id) } }
        }
        watchedPaths[id] = paths
    }

    private func stopWatching(_ id: UUID) {
        watchers.removeValue(forKey: id)
        watchedPaths.removeValue(forKey: id)
    }

    private func observeVolumes() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            volumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumesChanged() }
            })
        }
        volumeObservers.append(center.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.volumeWillUnmount(url) }
        })
    }

    private func volumesChanged() {
        // Un volume appena montato può impiegare un attimo a essere pronto.
        volumesChangedWork?.cancel()
        // Il montaggio di un volume qualsiasi non giustifica una nuova scansione delle NAS già a posto.
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.checkAll(networkMinAge: .infinity) } }
        volumesChangedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Un disco sta per essere espulso: interrompiamo subito le sincronizzazioni che lo usano,
    /// così non lo teniamo occupato.
    private func volumeWillUnmount(_ volume: URL?) {
        guard let volume else { return }
        let prefix = volume.standardizedFileURL.path
        for (id, state) in states {
            let onVolume = state.sides.values.contains {
                guard let path = $0.url?.path else { return false }
                return path == prefix || path.hasPrefix(prefix.hasSuffix("/") ? prefix : prefix + "/")
            }
            if onVolume {
                cancellations[id]?.cancel()
                stopWatching(id)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(periodicMinutes * 60), repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Le coppie su rete (scansione lenta) si ricontrollano al massimo ogni 30 minuti.
                    let minutes = max(self.periodicMinutes, 30)
                    self.checkAll(networkMinAge: TimeInterval(minutes * 60 - 30))
                }
            }
        }
    }

    // MARK: - Cronologia

    private func log(_ pair: SyncPair, _ message: String, kind: ActivityEntry.Kind = .info, details: [String] = []) {
        var lines = Array(details.prefix(maxDetailLines))
        if details.count > maxDetailLines { lines.append(String(localized: "… e altre \(details.count - maxDetailLines)")) }
        activity.insert(ActivityEntry(pairID: pair.id, pairName: pair.name, message: message, kind: kind, details: lines), at: 0)
        if activity.count > maxActivityEntries { activity.removeLast(activity.count - maxActivityEntries) }
        saveActivity()
    }

    func clearActivity() {
        activity.removeAll()
        saveActivity()
    }

    private func saveActivity() { Storage.save(activity, to: "activity.json") }
    private func savePairs() { Storage.save(pairs, to: "pairs.json") }

    // MARK: - Avvio al login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showAlert(String(localized: "Impossibile modificare l'avvio al login"), error.localizedDescription)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Finestre di sistema

    func chooseFolder(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = String(localized: "Scegli")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url?.standardizedFileURL : nil
    }

    private func confirmMerge(_ title: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(localized: "Alla prossima sincronizzazione il contenuto delle due cartelle verrà unito senza cancellare nulla. Le eliminazioni fatte mentre la cartella non era disponibile non verranno applicate.")
        alert.addButton(withTitle: String(localized: "Continua"))
        alert.addButton(withTitle: String(localized: "Annulla"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
