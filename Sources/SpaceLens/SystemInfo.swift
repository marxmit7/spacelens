import Foundation
import SwiftUI

struct DiskInfo {
    let total: Int64
    let available: Int64
    /// Free space including purgeable space macOS can reclaim on demand.
    let availableImportant: Int64

    var used: Int64 { max(total - available, 0) }
    var fractionUsed: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func load() -> DiskInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = v.volumeTotalCapacity else { return nil }
        let avail = Int64(v.volumeAvailableCapacity ?? 0)
        let important = v.volumeAvailableCapacityForImportantUsage ?? avail
        return DiskInfo(total: Int64(total), available: avail, availableImportant: important)
    }
}

struct APFSVolume: Identifiable {
    let id = UUID()
    let name: String
    let roles: [String]
    let used: Int64
    let device: String

    var isData: Bool { roles.contains("Data") }

    var roleDescription: String {
        if roles.contains("System") { return "macOS itself (sealed, read-only)" }
        if roles.contains("Data") { return "Your files + most of \u{201C}System Data\u{201D}" }
        if roles.contains("VM") { return "Swap memory - shrinks after a restart" }
        if roles.contains("Preboot") { return "Boot files - managed by macOS" }
        if roles.contains("Recovery") { return "Recovery system - managed by macOS" }
        if roles.contains("Update") { return "macOS update staging - install or restart to clear" }
        return roles.isEmpty ? "" : roles.joined(separator: ", ")
    }
}

struct SystemSnapshot {
    var volumes: [APFSVolume] = []
    var snapshots: [String] = []
    var swap = ""

    static func load() -> SystemSnapshot {
        var s = SystemSnapshot()
        s.volumes = loadVolumes()
        s.snapshots = Shell.runString("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("com.apple") }
        s.swap = Shell.runString("/usr/sbin/sysctl", ["-n", "vm.swapusage"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    private static func loadVolumes() -> [APFSVolume] {
        let data = Shell.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"]).out
        guard !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = plist["Containers"] as? [[String: Any]] else { return [] }

        for c in containers {
            let vols = (c["Volumes"] as? [[String: Any]]) ?? []
            let parsed: [APFSVolume] = vols.map { v in
                APFSVolume(
                    name: (v["Name"] as? String) ?? "?",
                    roles: (v["Roles"] as? [String]) ?? [],
                    used: (v["CapacityInUse"] as? NSNumber)?.int64Value ?? 0,
                    device: (v["DeviceIdentifier"] as? String) ?? ""
                )
            }
            if parsed.contains(where: { $0.roles.contains("Data") || $0.roles.contains("System") }) {
                return parsed.sorted { $0.used > $1.used }
            }
        }
        return []
    }
}

// MARK: - Quick cleanup catalog

enum SafetyLevel {
    case safe, review, caution

    var label: String {
        switch self {
        case .safe: return "Safe to clear"
        case .review: return "Check first"
        case .caution: return "Use the app's tool"
        }
    }

    var color: Color {
        switch self {
        case .safe: return .green
        case .review: return .orange
        case .caution: return .red
        }
    }
}

enum CleanMode {
    case contents      // delete what's inside, keep the folder
    case revealOnly    // too risky to bulk-delete; show where it is + a command
}

struct CleanupTarget: Identifiable {
    var id: String { path }
    let title: String
    let path: String
    let detail: String
    let level: SafetyLevel
    let mode: CleanMode
    var allowTrash = true
    var tip: String? = nil
    var size: Int64? = nil
}

enum CleanupCatalog {
    static func all() -> [CleanupTarget] {
        let h = Paths.home
        return [
            CleanupTarget(title: "Trash", path: h + "/.Trash",
                          detail: "Things you already deleted. The space only comes back once the Trash is emptied.",
                          level: .safe, mode: .contents, allowTrash: false),
            CleanupTarget(title: "App caches (yours)", path: h + "/Library/Caches",
                          detail: "Caches apps rebuild on demand: browsers, Homebrew, pip, Spotify, etc. Quit big apps first.",
                          level: .safe, mode: .contents, tip: "brew cleanup --prune=all"),
            CleanupTarget(title: "App caches (shared)", path: "/Library/Caches",
                          detail: "Caches shared by all users. Some items need your admin password.",
                          level: .safe, mode: .contents),
            CleanupTarget(title: "Xcode DerivedData", path: h + "/Library/Developer/Xcode/DerivedData",
                          detail: "Build output. Xcode recreates it on the next build.",
                          level: .safe, mode: .contents),
            CleanupTarget(title: "iOS DeviceSupport", path: h + "/Library/Developer/Xcode/iOS DeviceSupport",
                          detail: "Debug symbols per iOS version; re-downloaded when a device is plugged in.",
                          level: .safe, mode: .contents),
            CleanupTarget(title: "Xcode Archives", path: h + "/Library/Developer/Xcode/Archives",
                          detail: "Old app builds kept for crash symbolication.",
                          level: .review, mode: .contents),
            CleanupTarget(title: "iOS Simulators", path: h + "/Library/Developer/CoreSimulator",
                          detail: "Simulator devices and runtimes.",
                          level: .review, mode: .revealOnly, tip: "xcrun simctl delete unavailable"),
            CleanupTarget(title: "Docker", path: h + "/Library/Containers/com.docker.docker",
                          detail: "Docker's virtual disk: images, containers and volumes. Shrink it from inside Docker.",
                          level: .caution, mode: .revealOnly, tip: "docker system prune -a --volumes"),
            CleanupTarget(title: "OrbStack", path: h + "/.orbstack",
                          detail: "OrbStack Linux machines and containers.",
                          level: .caution, mode: .revealOnly, tip: "orb list"),
            CleanupTarget(title: "~/.cache (models, pip, uv, torch...)", path: h + "/.cache",
                          detail: "Hugging Face models, torch hub, pip/uv wheels and other tool caches. Models re-download when needed.",
                          level: .review, mode: .contents),
            CleanupTarget(title: "Ollama models", path: h + "/.ollama/models",
                          detail: "Local LLM weights. Remove the ones you don't use.",
                          level: .review, mode: .revealOnly, tip: "ollama list ; ollama rm <model>"),
            CleanupTarget(title: "LM Studio models", path: h + "/.lmstudio/models",
                          detail: "Local LLM weights downloaded by LM Studio.",
                          level: .review, mode: .revealOnly),
            CleanupTarget(title: "npm cache", path: h + "/.npm/_cacache",
                          detail: "Package download cache.",
                          level: .safe, mode: .contents, tip: "npm cache clean --force"),
            CleanupTarget(title: "Bun cache", path: h + "/.bun/install/cache",
                          detail: "Package download cache.", level: .safe, mode: .contents),
            CleanupTarget(title: "pnpm store", path: h + "/Library/pnpm/store",
                          detail: "Shared package store.", level: .safe, mode: .contents, tip: "pnpm store prune"),
            CleanupTarget(title: "Gradle caches", path: h + "/.gradle/caches",
                          detail: "Dependency and build caches.", level: .safe, mode: .contents),
            CleanupTarget(title: "Cargo registry", path: h + "/.cargo/registry",
                          detail: "Downloaded crate sources.", level: .safe, mode: .contents),
            CleanupTarget(title: "Rust toolchains", path: h + "/.rustup/toolchains",
                          detail: "Installed Rust toolchains.", level: .review, mode: .revealOnly,
                          tip: "rustup toolchain list"),
            CleanupTarget(title: "Hyperframes", path: h + "/.hyperframes",
                          detail: "Hyperframes renderer data and caches.", level: .review, mode: .revealOnly),
            CleanupTarget(title: "VS Code cached data", path: h + "/Library/Application Support/Code/CachedData",
                          detail: "Old editor builds' caches.", level: .safe, mode: .contents),
            CleanupTarget(title: "Cursor cached data", path: h + "/Library/Application Support/Cursor/CachedData",
                          detail: "Old editor builds' caches.", level: .safe, mode: .contents),
            CleanupTarget(title: "iPhone / iPad backups", path: h + "/Library/Application Support/MobileSync/Backup",
                          detail: "Local device backups. Delete old ones in Finder > your device > Manage Backups.",
                          level: .review, mode: .revealOnly),
            CleanupTarget(title: "iOS software updates", path: h + "/Library/iTunes/iPhone Software Updates",
                          detail: "Downloaded iOS installers.", level: .safe, mode: .contents),
            CleanupTarget(title: "Logs (yours)", path: h + "/Library/Logs",
                          detail: "App logs and crash reports.", level: .safe, mode: .contents),
            CleanupTarget(title: "Logs (system)", path: "/Library/Logs",
                          detail: "System-wide app logs.", level: .safe, mode: .contents),
            CleanupTarget(title: "Mail downloads", path: h + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
                          detail: "Attachments you opened from Mail.", level: .safe, mode: .contents),
            CleanupTarget(title: "Messages attachments", path: h + "/Library/Messages/Attachments",
                          detail: "Photos and files from chats. Delete big conversations from Messages instead.",
                          level: .review, mode: .revealOnly),
            CleanupTarget(title: "Downloads", path: h + "/Downloads",
                          detail: "Installers and files you downloaded.", level: .review, mode: .revealOnly),
            CleanupTarget(title: "Movies", path: h + "/Movies",
                          detail: "Video projects and renders.", level: .review, mode: .revealOnly),
            CleanupTarget(title: "Swap & sleep image", path: "/private/var/vm",
                          detail: "Virtual memory. Can't be deleted - restart the Mac to shrink it.",
                          level: .caution, mode: .revealOnly),
            CleanupTarget(title: "Temporary files", path: "/private/var/folders",
                          detail: "Per-app temp and cache folders. Restart the Mac to let macOS clear them.",
                          level: .caution, mode: .revealOnly),
        ]
    }
}
