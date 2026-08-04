import Foundation
import CoreServices

/// FSEvents live watcher: file-level events → incremental index maintenance
/// (creations / deletions / renames / metadata changes). Supports replaying
/// from a historical event ID, which together with index persistence gives
/// instant, lossless startup.
final class FSEventsWatcher {
    private var stream: FSEventStreamRef?
    private let index: FileIndex
    private let pathExcludes: Set<String>
    private let nameExcludes: Set<String>
    private let queue = DispatchQueue(label: "fsevents.reconcile", qos: .utility)
    private(set) var lastEventId: FSEventStreamEventId = 0
    var onIdsWrapped: (() -> Void)?       // event log purged → full rebuild required
    var onCatchUpDone: (() -> Void)?      // historical replay finished

    init(index: FileIndex, pathExcludes: Set<String>, nameExcludes: Set<String>) {
        self.index = index
        self.pathExcludes = pathExcludes
        self.nameExcludes = nameExcludes
    }

    func start(paths: [String], sinceWhen: FSEventStreamEventId) {
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, eventIds in
            guard let info = info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = unsafeBitCast(eventPaths, to: CFArray.self) as! [String]
            for i in 0..<numEvents {
                watcher.handleEvent(path: cfPaths[i], flags: eventFlags[i], id: eventIds[i])
            }
            watcher.eventsBatchDone()
        }

        let flags: UInt32 = UInt32(kFSEventStreamCreateFlagFileEvents)
            | UInt32(kFSEventStreamCreateFlagUseCFTypes)
            | UInt32(kFSEventStreamCreateFlagWatchRoot)

        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context,
                                          paths as CFArray, sinceWhen, 1.0,
                                          FSEventStreamCreateFlags(flags)) else { return }
        stream = s
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    static func currentEventId() -> FSEventStreamEventId {
        return FSEventsGetCurrentEventId()
    }

    // MARK: - Change notification (1 s throttle + trailing fire; the UI refreshes
    // the current search when it arrives)

    private var lastChangePost = Date.distantPast
    private var trailingPost: DispatchWorkItem?

    func eventsBatchDone() {
        let now = Date()
        if now.timeIntervalSince(lastChangePost) >= 1.0 {
            lastChangePost = now
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .telIndexChanged, object: nil)
            }
        } else if trailingPost == nil {
            let w = DispatchWorkItem { [weak self] in
                self?.trailingPost = nil
                self?.lastChangePost = Date()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .telIndexChanged, object: nil)
                }
            }
            trailingPost = w
            queue.asyncAfter(deadline: .now() + 1.0, execute: w)
        }
    }

    // MARK: - Event handling (runs serially on `queue`)

    private func handleEvent(path rawPath: String, flags: FSEventStreamEventFlags, id: FSEventStreamEventId) {
        if id > lastEventId { lastEventId = id }

        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagEventIdsWrapped) != 0 {
            onIdsWrapped?()
            return
        }
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone) != 0 {
            onCatchUpDone?()
            return
        }

        var path = rawPath
        if path.count > 1 && path.hasSuffix("/") { path = String(path.dropLast()) }
        guard !path.isEmpty else { return }
        if isExcluded(path) { return }

        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
            resyncSubtree(path)
            return
        }
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount) != 0 {
            let idx = index.resolve(path: path)
            if idx >= 0 { index.markDeadSubtree(idx) }
            return
        }
        reconcile(path)
    }

    private func isExcluded(_ path: String) -> Bool {
        // The path itself or any ancestor is on the exclusion list
        var p = path
        while true {
            if pathExcludes.contains(p) { return true }
            guard let slash = p.lastIndex(of: "/"), p != "/" else { break }
            p = slash == p.startIndex ? "/" : String(p[..<slash])
            if p == "/" { break }
        }
        // Name-based exclusions
        for comp in path.split(separator: "/") {
            if nameExcludes.contains(String(comp)) { return true }
        }
        return false
    }

    /// Reconcile a single path: exists on disk → ensure it is indexed with fresh
    /// metadata; missing → remove it from the index
    private func reconcile(_ path: String) {
        var st = stat()
        let exists = path.withCString { lstat($0, &st) } == 0

        let idx = index.resolve(path: path)

        if !exists {
            if idx >= 0 { index.markDeadSubtree(idx) }
            return
        }

        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let isLink = (st.st_mode & S_IFMT) == S_IFLNK
        let size = isDir ? Int64(0) : Int64(st.st_size)
        let mtime = Int64(st.st_mtimespec.tv_sec)
        let ctime = Int64(st.st_birthtimespec.tv_sec)

        if idx >= 0 {
            // Type change (file ↔ directory) is handled as delete + re-add
            let snap = index.snapshot()
            if snap.isDir(idx) != isDir {
                index.markDeadSubtree(idx)
                addPath(path, isDir: isDir, isLink: isLink, size: size, mtime: mtime, ctime: ctime)
            } else {
                index.updateMeta(idx, size: size, mtime: mtime, ctime: ctime)
            }
        } else {
            addPath(path, isDir: isDir, isLink: isLink, size: size, mtime: mtime, ctime: ctime)
        }
    }

    /// Add one path (creating any missing ancestor directories level by level);
    /// if it is a directory, scan its subtree synchronously
    private func addPath(_ path: String, isDir: Bool, isLink: Bool, size: Int64, mtime: Int64, ctime: Int64) {
        guard let slash = path.lastIndex(of: "/") else { return }
        let parentPath = slash == path.startIndex ? "/" : String(path[..<slash])
        let name = String(path[path.index(after: slash)...])
        guard !name.isEmpty else { return }
        if nameExcludes.contains(name) { return }

        var parentIdx = index.resolve(path: parentPath)
        if parentIdx < 0 {
            // Missing ancestors: create them recursively
            var st = stat()
            guard parentPath.withCString({ lstat($0, &st) }) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR else { return }
            addPath(parentPath, isDir: true, isLink: false, size: 0,
                    mtime: Int64(st.st_mtimespec.tv_sec), ctime: Int64(st.st_birthtimespec.tv_sec))
            parentIdx = index.resolve(path: parentPath)
            guard parentIdx >= 0 else { return }
        }

        // Guard against duplicate insertion under concurrency
        let existing = index.resolve(path: path)
        if existing >= 0 { return }

        let nfc = name.precomposedStringWithCanonicalMapping
        let item = ScannedItem(nameOrig: Array(nfc.utf8),
                               nameLower: Array(nfc.lowercased().utf8),
                               isDir: isDir, isSymlink: isLink,
                               size: size, mtime: mtime, ctime: ctime)
        let newIdx = index.appendSingle(parent: parentIdx, item: item)
        if isDir && !isLink && !pathExcludes.contains(path) {
            DiskScanner.scanSubtreeSync(index: index, dirIdx: newIdx, path: path,
                                        pathExcludes: pathExcludes, nameExcludes: nameExcludes)
        }
    }

    /// Directory needs a rescan (events were coalesced/dropped): drop the
    /// subtree and rebuild it
    private func resyncSubtree(_ path: String) {
        var st = stat()
        let exists = path.withCString { lstat($0, &st) } == 0
        let idx = index.resolve(path: path)
        if idx >= 0 { index.markDeadSubtree(idx) }
        guard exists, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        addPath(path, isDir: true, isLink: false, size: 0,
                mtime: Int64(st.st_mtimespec.tv_sec), ctime: Int64(st.st_birthtimespec.tv_sec))
    }
}
