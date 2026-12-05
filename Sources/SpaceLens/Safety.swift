import Foundation

/// Guard rails so a mis-click can't delete something macOS needs.
enum Safety {
    private static var protectedExact: Set<String> {
        let h = Paths.home
        return [
            "/", "/System", "/Users", "/Applications", "/Library", "/private", "/private/var",
            "/private/tmp", "/usr", "/usr/local", "/bin", "/sbin", "/opt", "/Volumes", "/cores", "/etc", "/var", "/tmp",
            "/Library/Caches", "/Library/Application Support", "/Library/Logs", "/Library/Preferences",
            h, h + "/Library", h + "/Library/Caches", h + "/Library/Application Support",
            h + "/Library/Containers", h + "/Library/Group Containers", h + "/Library/Preferences",
            h + "/Library/Logs", h + "/Library/Mobile Documents", h + "/Library/CloudStorage",
            h + "/Desktop", h + "/Documents", h + "/Downloads", h + "/Movies", h + "/Music",
            h + "/Pictures", h + "/Public", h + "/Applications", h + "/.Trash"
        ]
    }

    private static let protectedPrefixes = [
        "/System/", "/bin/", "/sbin/", "/private/etc/", "/private/var/db/", "/private/var/vm/",
        "/private/var/folders/", "/private/var/protected/", "/Library/Apple/",
        "/etc/", "/var/"
    ]

    /// Non-nil means: never delete this.
    static func blockReason(for rawPath: String) -> String? {
        var p = Paths.logical(rawPath)
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }

        if protectedExact.contains(p) {
            return "top-level or system folder. Open it and clean inside instead."
        }
        for pre in protectedPrefixes where p.hasPrefix(pre) {
            return "managed by macOS (\(pre.dropLast()))."
        }
        if p.hasPrefix("/usr/") && !p.hasPrefix("/usr/local/") {
            return "part of macOS."
        }
        // Hidden items at the root of the disk (.Spotlight-V100, .fseventsd, ...)
        let comps = p.split(separator: "/")
        if comps.count == 1, comps[0].hasPrefix(".") {
            return "macOS volume metadata."
        }
        return nil
    }

    /// Extra warning shown in the confirmation dialog.
    static func warning(for rawPath: String) -> String? {
        let p = Paths.logical(rawPath)
        let h = Paths.home
        if p.hasPrefix(h + "/Library/Mobile Documents/") {
            return "iCloud Drive: deleting here deletes it from iCloud on all your devices."
        }
        if p.hasPrefix(h + "/Library/CloudStorage/") {
            return "Cloud-synced folder: deleting here also deletes it from the cloud."
        }
        if p.hasPrefix(h + "/Library/Caches/") || p.hasPrefix("/Library/Caches/") {
            return nil
        }
        if p.hasPrefix(h + "/Library/") || p.hasPrefix("/Library/") {
            return "This is app data inside Library. Deleting it may reset or break an app - quit that app first."
        }
        if p.hasPrefix("/Applications/") {
            return "Deleting an app here uninstalls it."
        }
        return nil
    }
}

enum Deleter {
    static func delete(_ path: String, mode: DeleteMode) throws {
        let url = URL(fileURLWithPath: Paths.logical(path))
        switch mode {
        case .trash:
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        case .permanent:
            try FileManager.default.removeItem(at: url)
        }
    }

    static func deleteAsAdmin(_ paths: [String]) -> (ok: Bool, message: String) {
        let safe = paths
            .filter { Safety.blockReason(for: $0) == nil }
            .map { Shell.quote(Paths.logical($0)) }
        guard !safe.isEmpty else { return (false, "Nothing to delete.") }
        return Shell.runAsAdmin("/bin/rm -rf -- " + safe.joined(separator: " "))
    }
}
