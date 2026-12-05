import Foundation
import Darwin

final class ScanProgress {
    private let lock = NSLock()
    private var files = 0
    private var dirs = 0
    private var bytes: Int64 = 0
    private var current = ""
    private var cancelled = false

    func add(files f: Int, dirs d: Int, bytes b: Int64, current c: String) {
        lock.lock()
        files += f
        dirs += d
        bytes += b
        current = c
        lock.unlock()
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func snapshot() -> (files: Int, dirs: Int, bytes: Int64, current: String) {
        lock.lock(); defer { lock.unlock() }
        return (files, dirs, bytes, current)
    }
}

struct ScanResult {
    let root: FolderNode
    let largeFiles: [LargeFile]
    let unreadable: [String]
    let cancelled: Bool
    let duration: TimeInterval
}

/// Walks a folder tree and builds a size-sorted tree of FolderNodes.
/// Uses allocated size (what the file really takes on disk), skips symlinks,
/// stays on one volume, and counts hard-linked files once.
final class DiskScanner {
    static let smallFileThreshold: Int64 = 1 << 20      // files < 1 MB are grouped
    static let collapseThreshold: Int64 = 1 << 20       // folders < 1 MB aren't browsable
    static let largeFileThreshold: Int64 = 50 << 20     // "Largest Files" list
    private static let parallelDepth = 3

    let progress = ScanProgress()

    private let fm = FileManager()
    private let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .linkCountKey
    ]
    private let keySet: Set<URLResourceKey>
    private let lock = NSLock()
    private var largeFiles: [LargeFile] = []
    private var unreadable: [String] = []
    private var seenInodes = Set<String>()
    private var rootDevice: dev_t = 0

    init() {
        keySet = Set(keys)
    }

    func scan(path: String) -> ScanResult {
        let start = Date()
        rootDevice = Self.device(of: path) ?? 0
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let root = scanDirectory(url, name: path, depth: 0)
        root.rootPath = path
        root.parent = nil
        let large = largeFiles.sorted { $0.size > $1.size }
        return ScanResult(
            root: root,
            largeFiles: Array(large.prefix(300)),
            unreadable: unreadable.sorted(),
            cancelled: progress.isCancelled,
            duration: Date().timeIntervalSince(start)
        )
    }

    static func device(of path: String) -> dev_t? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return st.st_dev
    }

    private func scanDirectory(_ url: URL, name: String, depth: Int) -> FolderNode {
        let node = FolderNode(name: name, isDirectory: true)
        if progress.isCancelled { return node }

        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])
        } catch {
            node.unreadable = true
            lock.lock()
            if unreadable.count < 5000 { unreadable.append(url.path) }
            lock.unlock()
            return node
        }

        var subdirs: [(url: URL, name: String, isPackage: Bool)] = []
        var fileNodes: [FolderNode] = []
        var smallCount = 0
        var smallSize: Int64 = 0
        var filesTotal: Int64 = 0
        var fileCount = 0
        var localLarge: [LargeFile] = []

        for entry in entries {
            guard let rv = try? entry.resourceValues(forKeys: keySet) else { continue }
            if rv.isSymbolicLink == true { continue }
            let entryName = entry.lastPathComponent

            if rv.isDirectory == true {
                // Don't wander onto other volumes (external drives, autofs, etc.).
                if let dev = Self.device(of: entry.path), dev != rootDevice { continue }
                subdirs.append((entry, entryName, rv.isPackage == true))
                continue
            }

            var size = Int64(rv.totalFileAllocatedSize ?? rv.fileAllocatedSize ?? 0)
            if let links = rv.linkCount, links > 1 {
                var st = stat()
                if lstat(entry.path, &st) == 0 {
                    let key = "\(st.st_dev):\(st.st_ino)"
                    lock.lock()
                    let isNew = seenInodes.insert(key).inserted
                    lock.unlock()
                    if !isNew { size = 0 }
                }
            }

            fileCount += 1
            filesTotal += size
            if size >= Self.largeFileThreshold {
                localLarge.append(LargeFile(path: entry.path, size: size))
            }
            if size >= Self.smallFileThreshold {
                let f = FolderNode(name: entryName, isDirectory: false, size: size)
                f.fileCount = 1
                fileNodes.append(f)
            } else {
                smallCount += 1
                smallSize += size
            }
        }

        progress.add(files: fileCount, dirs: 1, bytes: filesTotal, current: url.path)
        if !localLarge.isEmpty {
            lock.lock(); largeFiles.append(contentsOf: localLarge); lock.unlock()
        }

        var dirNodes: [FolderNode] = []
        let dirs = subdirs
        if depth < Self.parallelDepth && dirs.count > 1 {
            var results = [FolderNode?](repeating: nil, count: dirs.count)
            let resultsLock = NSLock()
            DispatchQueue.concurrentPerform(iterations: dirs.count) { i in
                let d = dirs[i]
                let child = self.scanDirectory(d.url, name: d.name, depth: depth + 1)
                child.isPackage = d.isPackage
                resultsLock.lock()
                results[i] = child
                resultsLock.unlock()
            }
            dirNodes = results.compactMap { $0 }
        } else {
            for d in dirs {
                let child = scanDirectory(d.url, name: d.name, depth: depth + 1)
                child.isPackage = d.isPackage
                dirNodes.append(child)
            }
        }

        var total = filesTotal
        var count = fileCount
        for d in dirNodes {
            total += d.size
            count += d.fileCount
        }
        node.size = total
        node.fileCount = count

        if total < Self.collapseThreshold && depth > 0 {
            node.collapsed = true
            node.children = []
            return node
        }

        var kids = dirNodes + fileNodes
        if smallCount > 0 {
            let label = smallCount == 1 ? "1 smaller file" : "\(Fmt.count(smallCount)) smaller files"
            let agg = FolderNode(name: label, isDirectory: false, size: smallSize, isSynthetic: true)
            agg.fileCount = smallCount
            kids.append(agg)
        }
        kids.sort { $0.size > $1.size }
        for k in kids { k.parent = node }
        node.children = kids
        return node
    }
}

enum Sizer {
    /// Total allocated size of everything under `path` (no tree kept).
    static func quickSize(_ path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let en = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            guard let rv = try? u.resourceValues(forKeys: Set(keys)), rv.isRegularFile == true else { continue }
            total += Int64(rv.totalFileAllocatedSize ?? rv.fileAllocatedSize ?? 0)
        }
        return total
    }
}
