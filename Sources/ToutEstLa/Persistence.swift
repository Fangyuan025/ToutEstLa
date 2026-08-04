import Foundation

/// Index persistence: a compact binary format, compacted on save (dead entries
/// dropped, parent pointers remapped). Combined with the saved FSEvents event
/// ID this yields instant, lossless startup: load the index, replay the gap.
enum IndexPersistence {
    static let magic: UInt32 = 0x544C_4531   // "TLE1"
    static let version: UInt32 = 1

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ToutEstLa", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("index.bin")
    }

    /// Config fingerprint: a change in roots/exclusions invalidates the old index
    static func configHash(roots: [String], excludes: [String]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for s in (roots.sorted() + ["|"] + excludes.sorted()).joined(separator: "\u{1}").utf8 {
            h ^= UInt64(s)
            h = h &* 0x0000_0100_0000_01B3
        }
        return h
    }

    // MARK: - Saving

    static func save(index: FileIndex, lastEventId: UInt64, configHash: UInt64) {
        let snap = index.snapshot()
        var data = Data()
        data.reserveCapacity(snap.nameOrigBlob.count + snap.nameLowerBlob.count + snap.count * 40 + 4096)

        func put<T>(_ v: T) {
            var x = v
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        func putArray<T>(_ arr: [T]) {
            put(UInt64(arr.count))
            arr.withUnsafeBytes { data.append(contentsOf: $0) }
        }

        // Compaction: old → new mapping (roots are never dead; subtree-wide
        // marking guarantees a live entry always has a live parent chain)
        var remap = [Int32](repeating: -1, count: snap.count)
        var alive = 0
        for i in 0..<snap.count where snap.flags[i] & EFlag.dead == 0 {
            remap[i] = Int32(alive)
            alive += 1
        }

        var newOrigBlob = [UInt8](); newOrigBlob.reserveCapacity(snap.nameOrigBlob.count)
        var newOrigOff: [UInt32] = [0]; newOrigOff.reserveCapacity(alive + 1)
        var newLowerBlob = [UInt8](); newLowerBlob.reserveCapacity(snap.nameLowerBlob.count)
        var newLowerOff: [UInt32] = [0]; newLowerOff.reserveCapacity(alive + 1)
        var newParents = [Int32](); newParents.reserveCapacity(alive)
        var newSizes = [Int64](); newSizes.reserveCapacity(alive)
        var newMtimes = [Int64](); newMtimes.reserveCapacity(alive)
        var newCtimes = [Int64](); newCtimes.reserveCapacity(alive)
        var newFlags = [UInt8](); newFlags.reserveCapacity(alive)
        var newRootNames: [(Int32, String)] = []

        for i in 0..<snap.count where remap[i] >= 0 {
            let (olo, ohi) = snap.origNameRange(Int32(i))
            newOrigBlob.append(contentsOf: snap.nameOrigBlob[olo..<ohi])
            newOrigOff.append(UInt32(newOrigBlob.count))
            let (llo, lhi) = snap.lowerNameRange(Int32(i))
            newLowerBlob.append(contentsOf: snap.nameLowerBlob[llo..<lhi])
            newLowerOff.append(UInt32(newLowerBlob.count))
            let p = snap.parents[i]
            newParents.append(p >= 0 ? remap[Int(p)] : -1)
            newSizes.append(snap.sizes[i])
            newMtimes.append(snap.mtimes[i])
            newCtimes.append(snap.ctimes[i])
            newFlags.append(snap.flags[i])
            if snap.flags[i] & EFlag.root != 0 {
                newRootNames.append((remap[i], snap.rootNames[Int32(i)] ?? "/"))
            }
        }

        put(magic); put(version)
        put(UInt64(alive))
        put(lastEventId)
        put(configHash)
        putArray(newOrigBlob); putArray(newOrigOff)
        putArray(newLowerBlob); putArray(newLowerOff)
        putArray(newParents)
        putArray(newSizes); putArray(newMtimes); putArray(newCtimes)
        putArray(newFlags)
        put(UInt64(newRootNames.count))
        for (idx, name) in newRootNames {
            put(idx)
            let utf8 = Array(name.utf8)
            put(UInt32(utf8.count))
            data.append(contentsOf: utf8)
        }

        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Loading

    /// On success returns (index, last event ID)
    static func load(expectedConfigHash: UInt64) -> (FileIndex, UInt64)? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        var off = 0

        func take<T>(_ type: T.Type) -> T? {
            let sz = MemoryLayout<T>.size
            guard off + sz <= data.count else { return nil }
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: off, as: T.self) }
            off += sz
            return v
        }
        func takeArray<T>(_ type: T.Type) -> [T]? {
            guard let cnt64 = take(UInt64.self) else { return nil }
            let cnt = Int(cnt64)
            let bytes = cnt * MemoryLayout<T>.stride
            guard off + bytes <= data.count else { return nil }
            var arr = [T]()
            arr.reserveCapacity(cnt)
            data.withUnsafeBytes { raw in
                let base = raw.baseAddress! + off
                for i in 0..<cnt {
                    arr.append(base.loadUnaligned(fromByteOffset: i * MemoryLayout<T>.stride, as: T.self))
                }
            }
            off += bytes
            return arr
        }

        guard take(UInt32.self) == magic, take(UInt32.self) == version,
              let count64 = take(UInt64.self),
              let eventId = take(UInt64.self),
              let cfgHash = take(UInt64.self),
              cfgHash == expectedConfigHash else { return nil }
        let count = Int(count64)

        guard let origBlob = takeArray(UInt8.self),
              let origOff = takeArray(UInt32.self),
              let lowerBlob = takeArray(UInt8.self),
              let lowerOff = takeArray(UInt32.self),
              let parents = takeArray(Int32.self),
              let sizes = takeArray(Int64.self),
              let mtimes = takeArray(Int64.self),
              let ctimes = takeArray(Int64.self),
              let flags = takeArray(UInt8.self),
              parents.count == count, flags.count == count,
              origOff.count == count + 1, lowerOff.count == count + 1 else { return nil }

        guard let rootCount64 = take(UInt64.self) else { return nil }
        var rootNames: [Int32: String] = [:]
        var rootIndices: [Int32] = []
        for _ in 0..<Int(rootCount64) {
            guard let idx = take(Int32.self), let len = take(UInt32.self),
                  off + Int(len) <= data.count else { return nil }
            let name = String(decoding: data[data.index(data.startIndex, offsetBy: off)..<data.index(data.startIndex, offsetBy: off + Int(len))], as: UTF8.self)
            off += Int(len)
            rootNames[idx] = name
            rootIndices.append(idx)
        }

        let index = FileIndex()
        index.restore(nameOrigBlob: origBlob, nameOrigOff: origOff,
                      nameLowerBlob: lowerBlob, nameLowerOff: lowerOff,
                      parents: parents, sizes: sizes, mtimes: mtimes, ctimes: ctimes,
                      flags: flags, rootNames: rootNames, rootIndices: rootIndices)
        return (index, eventId)
    }
}

extension FileIndex {
    /// Restore from persisted data (rebuilds the firstChild/nextSibling chains)
    func restore(nameOrigBlob: [UInt8], nameOrigOff: [UInt32],
                 nameLowerBlob: [UInt8], nameLowerOff: [UInt32],
                 parents: [Int32], sizes: [Int64], mtimes: [Int64], ctimes: [Int64],
                 flags: [UInt8], rootNames: [Int32: String], rootIndices: [Int32]) {
        wlock(); defer { unlock() }
        self.nameOrigBlob = nameOrigBlob
        self.nameOrigOff = nameOrigOff
        self.nameLowerBlob = nameLowerBlob
        self.nameLowerOff = nameLowerOff
        self.parents = parents
        self.sizes = sizes
        self.mtimes = mtimes
        self.ctimes = ctimes
        self.flags = flags
        self.rootNames = rootNames
        self.rootIndices = rootIndices
        let n = parents.count
        self.firstChild = [Int32](repeating: -1, count: n)
        self.nextSibling = [Int32](repeating: -1, count: n)
        for i in 0..<n {
            let p = parents[i]
            if p >= 0 {
                nextSibling[i] = firstChild[Int(p)]
                firstChild[Int(p)] = Int32(i)
            }
        }
    }
}
