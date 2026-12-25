// The folder outline behind the sidebar, the 2D graph and the 3D view.
import Foundation

public final class FolderNode: Identifiable, @unchecked Sendable {
    public let path: String, name: String
    public var count = 0, folders: [FolderNode] = [], files: [(id: String, name: String)] = [], tint = -1
    public var id: String { path.isEmpty ? "/" : path }
    init(_ path: String, _ name: String) { self.path = path; self.name = name }

    /// Builds the outline from file places. Empty folders are included when they are listed.
    public static func build(_ title: String, places: [(id: String, rel: String)], dirs: [String] = []) -> FolderNode {
        let root = FolderNode("", title)
        var by: [String: FolderNode] = ["": root]
        func node(_ p: String) -> FolderNode {
            if let n = by[p] { return n }
            let n = FolderNode(p, p.baseName)
            by[p] = n
            node(p.parentRel).folders.append(n)
            return n
        }
        for d in dirs { _ = node(d) }
        for f in places {
            node(f.rel.parentRel).files.append((f.id, f.rel.baseName))
            root.count += 1
            for p in f.rel.parentRel.pathPrefixes { by[p]!.count += 1 }
        }
        func order(_ n: FolderNode) {
            n.folders.sort { cpLess($0.name.lowercased(), $1.name.lowercased()) }
            n.files.sort { cpLess($0.name.lowercased(), $1.name.lowercased()) }
            n.folders.forEach(order)
        }
        func paint(_ n: FolderNode, _ t: Int) { n.tint = t; n.folders.forEach { paint($0, t) } }
        order(root)
        for (i, f) in root.folders.enumerated() { paint(f, i % 7) }
        return root
    }
    public static func current(_ t: Tree, title: String? = nil) -> FolderNode { build(title ?? t.root.baseName, places: t.files.map { ($0.id, $0.rel) }, dirs: t.dirs) }
    public static func proposed(_ p: Proposal, title: String? = nil) -> FolderNode { build(title ?? p.label, places: p.targets.map { ($0.key, $0.value) }.sorted { cpLess($0.1, $1.1) }) }
    public func find(_ p: String) -> FolderNode? {
        if p == path { return self }
        for f in folders where p.isUnder(f.path) { return f.find(p) }
        return nil
    }
}
