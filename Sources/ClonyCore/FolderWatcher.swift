import CoreServices
import Foundation

/// Osserva una o più cartelle con FSEvents e chiama `onChange` quando qualcosa cambia.
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void

    public init(paths: [String], latency: TimeInterval = 1.0, onChange: @escaping () -> Void) {
        self.onChange = onChange

        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = (unsafeBitCast(eventPaths, to: NSArray.self) as? [String]) ?? []
            // Le modifiche ai soli file ignorati (es. .DS_Store scritto dal Finder) non contano.
            let relevant = paths.prefix(count).contains { !Scanner.isIgnored(($0 as NSString).lastPathComponent) }
            if relevant || paths.isEmpty { watcher.onChange() }
        }

        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer
        stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags))

        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "dev.marcosalvatore.clony.watcher"))
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
