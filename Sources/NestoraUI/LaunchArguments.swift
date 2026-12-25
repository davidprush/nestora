import Foundation
import NestoraCore

/// Folder arguments given on the command line, for example `open -n Nestora.app --args FOLDER` or `Nestora FOLDER`.
/// SwiftUI opens no window when it is started with a path argument, so Nestora starts itself again once without those
/// arguments and remembers them. When the window is up, the first remembered argument that is an existing folder is opened.
public enum LaunchArguments {
    static let marker = "NESTORA_LAUNCH_RESTARTED", remembered = "NESTORA_LAUNCH_PATHS"

    /// Call before SwiftUI starts. Returns the path arguments after a restart, otherwise an empty list.
    public static func takePathArguments() -> [String] {
        if getenv(marker) != nil {
            let saved = getenv(remembered).map { String(cString: $0) } ?? ""
            unsetenv(marker); unsetenv(remembered)
            return saved.isEmpty ? [] : saved.components(separatedBy: "\n")
        }
        let all = CommandLine.arguments, rest = Array(all.dropFirst())
        let paths = rest.filter { !$0.hasPrefix("-") }
        guard !paths.isEmpty, let exe = Bundle.main.executablePath ?? all.first else { return [] }
        setenv(marker, "1", 1)
        setenv(remembered, paths.joined(separator: "\n"), 1)
        var kept: [UnsafeMutablePointer<CChar>?] = [strdup(exe)] + rest.filter { $0.hasPrefix("-") }.map { strdup($0) }
        kept.append(nil)
        execv(exe, &kept)
        // Starting again failed: carry on in this process and still open the folder if a window appears.
        unsetenv(marker); unsetenv(remembered)
        return paths
    }

    /// The first argument that names an existing folder, as a full path. Files and missing paths are skipped.
    public static func existingFolder(in arguments: [String], cwd: String = FileManager.default.currentDirectoryPath) -> String? {
        for a in arguments where !a.isEmpty && !a.hasPrefix("-") {
            var p = a
            if p.hasPrefix("file://"), let u = URL(string: p), u.isFileURL { p = u.path }
            p = (p as NSString).expandingTildeInPath
            if !p.hasPrefix("/") { p = (cwd as NSString).appendingPathComponent(p) }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { return FS.resolve(p) }
        }
        return nil
    }
}
