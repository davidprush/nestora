// Checks for every folder a person types or picks.
import Foundation

public enum PathCheck {
    public enum Role: String {
        case root = "folder to organise", vault = "PARA vault (read-only)", files = "files/attachments folder"
        case staging = "staging folder", export = "export folder", index = "index file"
        var writable: Bool { self == .staging || self == .export }
    }
    static let dataless: UInt32 = 0x4000_0000
    public static func check(_ value: String, _ role: Role, mustExist: Bool = false, avoid: [String] = []) throws -> String {
        let what = role.rawValue, text = value.trimmed
        func refuse(_ m: String) -> NestoraError { NestoraError(.refused, m) }
        if text.isEmpty { throw refuse("Type the \(what) path.") }
        if text.unicodeScalars.contains("\0") { throw refuse("The \(what) path contains an invalid character.") }
        let p = FS.resolve(text)
        if p.isUnder(FS.resolve(FS.home + "/Desktop")) { throw refuse("Refusing ~/Desktop for the \(what). Use a work folder instead.") }
        if role == .root {
            let home = FS.resolve(FS.home), system = ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/etc", "/private/etc", "/opt", home + "/Library"]
            if p == "/" || p == "/Users" || p == "/Volumes" || p == home || system.contains(where: { p.isUnder($0) }) { throw refuse("Choose a folder of your own files. System folders and a whole home folder are not organised.") }
        }
        if p.baseName.hasPrefix("."), p.baseName.hasSuffix(".icloud") { throw refuse("The \(what) is an iCloud placeholder (not downloaded). Download it in Finder first.") }
        let st = FS.stat(p)
        if let st, st.raw.flags & dataless != 0 { throw refuse("The \(what) is an iCloud placeholder (dataless). Download it in Finder first.") }
        if mustExist {
            guard let st else { throw refuse("The \(what) does not exist: check the path.") }
            if !st.isDir { throw refuse("The \(what) is not a folder.") }
        }
        if role.writable {
            if p.isUnder(FS.resolve(FS.home + "/Library/Mobile Documents")) { throw refuse("Refusing iCloud Drive for the \(what): files there can be evicted. Use a local folder.") }
            for o in avoid where !o.isEmpty && p.isUnder(FS.resolve(o)) {
                throw refuse("The \(what) must be outside \(FS.resolve(o).baseName) (Nestora never writes into the scanned folder or the vault).")
            }
        }
        return p
    }
}
