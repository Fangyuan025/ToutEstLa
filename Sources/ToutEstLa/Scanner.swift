import Foundation
import Darwin

// attr.h constants (defined locally to avoid C-macro import symbol/type issues)
private let A_CMN_RETURNED_ATTRS: UInt32 = 0x8000_0000
private let A_CMN_NAME: UInt32 = 0x0000_0001
private let A_CMN_OBJTYPE: UInt32 = 0x0000_0008
private let A_CMN_CRTIME: UInt32 = 0x0000_0200
private let A_CMN_MODTIME: UInt32 = 0x0000_0400
private let A_FILE_DATALENGTH: UInt32 = 0x0000_0200

private let VT_REG: UInt32 = 1
private let VT_DIR: UInt32 = 2
private let VT_LNK: UInt32 = 5

/// Read all children of a single directory via getattrlistbulk (one syscall
/// returns a whole batch of names + types + times + sizes).
/// Returns nil if the directory cannot be opened (e.g. permission denied).
func readDirectoryBulk(path: String, nameExcludes: Set<String>) -> [ScannedItem]? {
    let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_DIRECTORY, 0) }
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var al = attrlist()
    al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    al.commonattr = attrgroup_t(A_CMN_RETURNED_ATTRS | A_CMN_NAME | A_CMN_OBJTYPE | A_CMN_CRTIME | A_CMN_MODTIME)
    al.fileattr = attrgroup_t(A_FILE_DATALENGTH)

    let bufSize = 512 * 1024
    let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
    defer { buf.deallocate() }

    var items: [ScannedItem] = []

    while true {
        let n = getattrlistbulk(fd, &al, buf, bufSize, 0)
        if n <= 0 { break }
        var p = buf
        for _ in 0..<n {
            let entryLen = p.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            var off = 4
            let returned = p.loadUnaligned(fromByteOffset: off, as: attribute_set_t.self)
            off += MemoryLayout<attribute_set_t>.size

            var nameBytes: [UInt8] = []
            if returned.commonattr & attrgroup_t(A_CMN_NAME) != 0 {
                let ref = p.loadUnaligned(fromByteOffset: off, as: attrreference_t.self)
                let namePtr = (p + off + Int(ref.attr_dataoffset)).assumingMemoryBound(to: UInt8.self)
                var len = Int(ref.attr_length)
                // attr_length includes the trailing NUL
                while len > 0 && namePtr[len - 1] == 0 { len -= 1 }
                nameBytes = Array(UnsafeBufferPointer(start: namePtr, count: len))
                off += MemoryLayout<attrreference_t>.size
            }
            var objType: UInt32 = 0
            if returned.commonattr & attrgroup_t(A_CMN_OBJTYPE) != 0 {
                objType = p.loadUnaligned(fromByteOffset: off, as: UInt32.self)
                off += 4
            }
            var ctime: Int64 = 0
            if returned.commonattr & attrgroup_t(A_CMN_CRTIME) != 0 {
                ctime = p.loadUnaligned(fromByteOffset: off, as: Int64.self)
                off += MemoryLayout<timespec>.size
            }
            var mtime: Int64 = 0
            if returned.commonattr & attrgroup_t(A_CMN_MODTIME) != 0 {
                mtime = p.loadUnaligned(fromByteOffset: off, as: Int64.self)
                off += MemoryLayout<timespec>.size
            }
            var size: Int64 = 0
            if returned.fileattr & attrgroup_t(A_FILE_DATALENGTH) != 0 {
                size = p.loadUnaligned(fromByteOffset: off, as: Int64.self)
                off += 8
            }
            p += Int(entryLen)

            guard !nameBytes.isEmpty else { continue }
            // Name normalization: NFC composed form, so CJK/accented characters
            // match consistently between the index and typed queries
            let raw = String(decoding: nameBytes, as: UTF8.self)
            let nfc = raw.precomposedStringWithCanonicalMapping
            if nameExcludes.contains(nfc) { continue }
            let isDir = objType == VT_DIR
            let isLink = objType == VT_LNK
            items.append(ScannedItem(
                nameOrig: Array(nfc.utf8),
                nameLower: Array(nfc.lowercased().utf8),
                isDir: isDir, isSymlink: isLink,
                size: (isDir || objType != VT_REG) ? 0 : size,
                mtime: mtime, ctime: ctime))
        }
    }
    return items
}

/// Multithreaded full-disk scanner: a work queue plus N worker threads; each
/// worker repeatedly pops a directory, bulk-reads its children into the index,
/// and pushes subdirectories back onto the queue.
final class DiskScanner {
    private let index: FileIndex
    private let pathExcludes: Set<String>
    private let nameExcludes: Set<String>
    private let workerCount: Int

    private let cond = NSCondition()
    private var stack: [(Int32, String)] = []
    private var outstanding = 0
    private var cancelled = false
    private var completionFired = false
    private var onComplete: (() -> Void)?

    private(set) var deniedDirs = 0   // directories denied by permissions (for the FDA hint)
    private let statsLock = NSLock()

    init(index: FileIndex, pathExcludes: Set<String>, nameExcludes: Set<String>, workers: Int = 0) {
        self.index = index
        self.pathExcludes = pathExcludes
        self.nameExcludes = nameExcludes
        self.workerCount = workers > 0 ? workers : min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
    }

    func start(roots: [String], completion: @escaping () -> Void) {
        onComplete = completion
        for root in roots {
            let rootIdx = index.addRoot(path: root)
            push(rootIdx, root)
        }
        for i in 0..<workerCount {
            let t = Thread { [weak self] in self?.workerLoop() }
            t.name = "scanner.\(i)"
            t.qualityOfService = .utility
            t.start()
        }
    }

    func cancel() {
        cond.lock()
        cancelled = true
        stack.removeAll()
        cond.broadcast()
        cond.unlock()
    }

    private func push(_ idx: Int32, _ path: String) {
        cond.lock()
        stack.append((idx, path))
        outstanding += 1
        cond.signal()
        cond.unlock()
    }

    private func pop() -> (Int32, String)? {
        cond.lock()
        defer { cond.unlock() }
        while stack.isEmpty && outstanding > 0 && !cancelled {
            cond.wait()
        }
        if cancelled || (stack.isEmpty && outstanding == 0) { return nil }
        return stack.removeLast()
    }

    private func done() {
        cond.lock()
        outstanding -= 1
        let finished = outstanding == 0 && !cancelled
        if outstanding == 0 { cond.broadcast() }
        let shouldFire = finished && !completionFired
        if shouldFire { completionFired = true }
        cond.unlock()
        if shouldFire { onComplete?() }
    }

    private func workerLoop() {
        while let (dirIdx, path) = pop() {
            processDir(dirIdx, path)
            done()
        }
    }

    private func processDir(_ dirIdx: Int32, _ path: String) {
        guard let items = readDirectoryBulk(path: path, nameExcludes: nameExcludes) else {
            if errno == EACCES || errno == EPERM {
                statsLock.lock(); deniedDirs += 1; statsLock.unlock()
            }
            return
        }
        guard !items.isEmpty else { return }
        let idxs = index.appendBatch(parent: dirIdx, items: items)
        for (k, it) in items.enumerated() where it.isDir {
            let name = String(decoding: it.nameOrig, as: UTF8.self)
            let childPath = path == "/" ? "/" + name : path + "/" + name
            if pathExcludes.contains(childPath) { continue }
            push(idxs[k], childPath)
        }
    }

    /// Synchronously scan one subtree (single-threaded; used when FSEvents
    /// incremental updates discover a newly created directory)
    static func scanSubtreeSync(index: FileIndex, dirIdx: Int32, path: String,
                                pathExcludes: Set<String>, nameExcludes: Set<String>) {
        var work: [(Int32, String)] = [(dirIdx, path)]
        while let (di, p) = work.popLast() {
            guard let items = readDirectoryBulk(path: p, nameExcludes: nameExcludes) else { continue }
            guard !items.isEmpty else { continue }
            let idxs = index.appendBatch(parent: di, items: items)
            for (k, it) in items.enumerated() where it.isDir {
                let name = String(decoding: it.nameOrig, as: UTF8.self)
                let childPath = p == "/" ? "/" + name : p + "/" + name
                if pathExcludes.contains(childPath) { continue }
                work.append((idxs[k], childPath))
            }
        }
    }
}
