// Explicit conflict policies for file moves and organization applies.
// Never silently overwrites or permanently deletes a file; superseded files are staged under _Conflicts/ for full undo.
import Foundation

public enum ConflictPolicy: String, CaseIterable, Sendable {
    case skip = "skip"
    case rename = "rename"
    case prompt = "prompt"
    case keepNewest = "keep_newest"
    case keepLargest = "keep_largest"

    public var label: String {
        switch self {
        case .skip: return "Skip existing"
        case .rename: return "Rename with suffix"
        case .prompt: return "Prompt / Review"
        case .keepNewest: return "Keep newest"
        case .keepLargest: return "Keep largest"
        }
    }

    public var shortLabel: String {
        switch self {
        case .skip: return "Skip"
        case .rename: return "Version"
        case .prompt: return "Review"
        case .keepNewest: return "Keep newest"
        case .keepLargest: return "Keep largest"
        }
    }

    public static func parse(_ raw: String) -> ConflictPolicy {
        switch raw.trimmed.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "skip": return .skip
        case "rename", "version": return .rename
        case "prompt", "review": return .prompt
        case "keep_newest", "newest": return .keepNewest
        case "keep_largest", "largest": return .keepLargest
        default: return .prompt
        }
    }
}

public struct ConflictResolution: Sendable {
    public var pairs: [MovePair] = []
    public var skipped: [(src: String, dst: String, reason: String)] = []
    public var prompts: [(src: String, dst: String, reason: String)] = []
    public var superseded: [MovePair] = []
}

public enum ConflictResolver {
    public static let conflictFolder = "_Conflicts"

    /// Resolve destination conflicts according to the chosen policy without touching disk.
    public static func resolve(root: String, pairs: [MovePair], policy: ConflictPolicy) -> ConflictResolution {
        var res = ConflictResolution()
        var claimed = Set<String>()
        let sources = Set(pairs.map { $0.src.lowercased() })

        func existsOnDisk(_ rel: String) -> Bool {
            FS.lexists(root + "/" + rel)
        }
        func uniquePath(_ rel: String) -> String {
            let dir = rel.parentRel
            let base = rel.baseName
            let parts = TidyNames.splitExt(base)
            var n = 2
            while true {
                let extDot = parts.ext.isEmpty ? "" : (parts.ext.hasPrefix(".") ? parts.ext : "." + parts.ext)
                let candidate = joinPath(dir, "\(parts.stem)-\(n)\(extDot)")
                let key = candidate.lowercased()
                if !claimed.contains(key) && !existsOnDisk(candidate) {
                    return candidate
                }
                n += 1
            }
        }
        func conflictArchivePath(_ rel: String) -> String {
            let base = joinPath(conflictFolder, rel)
            if !claimed.contains(base.lowercased()) && !existsOnDisk(base) { return base }
            return uniquePath(base)
        }

        for (src, dst) in pairs {
            let dstKey = dst.lowercased()
            let caseOnly = src.lowercased() == dstKey
            let hitsDisk = !caseOnly && existsOnDisk(dst) && !sources.contains(dstKey)
            let hitsBatch = claimed.contains(dstKey)

            if !hitsDisk && !hitsBatch {
                claimed.insert(dstKey)
                res.pairs.append((src, dst))
                continue
            }

            switch policy {
            case .skip:
                res.skipped.append((src, dst, "Destination already exists (policy: skip)"))

            case .rename:
                let renamed = uniquePath(dst)
                claimed.insert(renamed.lowercased())
                res.pairs.append((src, renamed))

            case .prompt:
                res.prompts.append((src, dst, "Destination conflict requires review: \(dst)"))

            case .keepNewest:
                if hitsDisk, let sStat = FS.lstat(root + "/" + src), let dStat = FS.lstat(root + "/" + dst) {
                    if sStat.mtimeNs > dStat.mtimeNs {
                        let archive = conflictArchivePath(dst)
                        claimed.insert(archive.lowercased())
                        claimed.insert(dstKey)
                        res.superseded.append((dst, archive))
                        res.pairs.append((src, dst))
                    } else {
                        res.skipped.append((src, dst, "Existing destination is newer or equal (policy: keep newest)"))
                    }
                } else {
                    res.skipped.append((src, dst, "Earlier item kept in batch (policy: keep newest)"))
                }

            case .keepLargest:
                if hitsDisk, let sStat = FS.lstat(root + "/" + src), let dStat = FS.lstat(root + "/" + dst) {
                    if sStat.size > dStat.size {
                        let archive = conflictArchivePath(dst)
                        claimed.insert(archive.lowercased())
                        claimed.insert(dstKey)
                        res.superseded.append((dst, archive))
                        res.pairs.append((src, dst))
                    } else {
                        res.skipped.append((src, dst, "Existing destination is larger or equal (policy: keep largest)"))
                    }
                } else {
                    res.skipped.append((src, dst, "Earlier item kept in batch (policy: keep largest)"))
                }
            }
        }
        return res
    }
}
