import Foundation
import AppKit

/// One folder or file in the scanned tree.
final class FolderNode: Identifiable {
    let id = UUID()
    let name: String
    let isDirectory: Bool
    /// "N smaller files" aggregate row; not a real item on disk.
    let isSynthetic: Bool
    var isPackage = false
    var size: Int64
    var fileCount = 0
    var children: [FolderNode] = []
    /// Small folder whose children were dropped to save memory.
    var collapsed = false
    /// Folder could not be listed (permissions / TCC).
    var unreadable = false
    /// Something inside was deleted; contents no longer browsable until rescan.
    var stale = false
    weak var parent: FolderNode?
    /// Only set on the root node.
    var rootPath: String?

    init(name: String, isDirectory: Bool, size: Int64 = 0, isSynthetic: Bool = false) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.isSynthetic = isSynthetic
    }

    var path: String {
        if let rootPath = rootPath { return rootPath }
        guard let parent = parent else { return name }
        let p = parent.path
        return p.hasSuffix("/") ? p + name : p + "/" + name
    }

    var canDrill: Bool { isDirectory && !isSynthetic && !children.isEmpty }

    /// Root ... self
    var ancestors: [FolderNode] {
        var chain: [FolderNode] = []
        var n: FolderNode? = self
        while let c = n {
            chain.append(c)
            n = c.parent
        }
        return chain.reversed()
    }
}

struct LargeFile: Identifiable {
    let id = UUID()
    let path: String
    let size: Int64
}

struct DeleteItem: Hashable {
    let path: String
    let size: Int64
}

enum DeleteMode {
    case trash, permanent
}

// MARK: - Paths

enum Paths {
    static let dataVolume = "/System/Volumes/Data"

    static let home: String = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }()

    /// "/System/Volumes/Data/Users/x" -> "/Users/x" (same file via firmlink).
    static func logical(_ path: String) -> String {
        if path == dataVolume { return "/" }
        if path.hasPrefix(dataVolume + "/") {
            return String(path.dropFirst(dataVolume.count))
        }
        return path
    }

    static func pretty(_ path: String) -> String {
        let p = logical(path)
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~" + String(p.dropFirst(home.count)) }
        return p
    }

    static func parent(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }
}

// MARK: - Formatting

enum Fmt {
    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    static func bytes(_ n: Int64) -> String {
        byteFormatter.string(fromByteCount: max(n, 0))
    }

    static func count(_ n: Int) -> String {
        numberFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func percentWhole(_ f: Double) -> String {
        "\(Int((min(max(f, 0), 1) * 100).rounded()))%"
    }

    static func percent(_ part: Int64, of whole: Int64) -> String {
        guard whole > 0 else { return "" }
        let v = Double(part) / Double(whole) * 100
        if v < 0.1 { return "<0.1%" }
        return v < 10 ? String(format: "%.1f%%", v) : String(format: "%.0f%%", v)
    }
}

// MARK: - Shell

enum Shell {
    @discardableResult
    static func run(_ launchPath: String, _ args: [String]) -> (status: Int32, out: Data, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return (-1, Data(), error.localizedDescription)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, outData, String(decoding: errData, as: UTF8.self))
    }

    static func runString(_ launchPath: String, _ args: [String]) -> String {
        String(decoding: run(launchPath, args).out, as: UTF8.self)
    }

    /// Runs a shell command as root, showing the standard macOS password prompt.
    static func runAsAdmin(_ command: String) -> (ok: Bool, message: String) {
        let r = run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with administrator privileges",
            "-e", "end run",
            command
        ])
        if r.status == 0 { return (true, String(decoding: r.out, as: UTF8.self)) }
        if r.err.contains("-128") { return (false, "Cancelled.") }
        return (false, r.err.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Permissions

enum Permissions {
    /// Probes several TCC-protected locations; any one readable means access is on.
    static func hasFullDiskAccess() -> Bool {
        let h = Paths.home
        let fm = FileManager.default
        if let fh = FileHandle(forReadingAtPath: h + "/Library/Application Support/com.apple.TCC/TCC.db") {
            try? fh.close()
            return true
        }
        let probes = [
            "/Library/Safari", "/Library/Mail", "/Library/Messages", "/Library/Suggestions",
            "/Library/HomeKit", "/Library/Application Support/com.apple.TCC",
            "/Library/Containers/com.apple.Safari", "/Library/Metadata/CoreSpotlight"
        ].map { h + $0 }
        var sawProtected = false
        for p in probes where fm.fileExists(atPath: p) {
            sawProtected = true
            if (try? fm.contentsOfDirectory(atPath: p)) != nil { return true }
        }
        // Nothing protected to test against: don't nag.
        return !sawProtected
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
