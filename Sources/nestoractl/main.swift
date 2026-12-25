import Foundation
import NestoraCore

setvbuf(stdout, nil, _IOLBF, 0)
do { exit(try Commands(Array(CommandLine.arguments.dropFirst())).run()) } catch let e as UsageError { FileHandle.standardError.write(Data((e.text + "\n").utf8)); exit(2) } catch {
    FileHandle.standardError.write(Data((describe(error) + "\n").utf8))
    exit((error as? NestoraError)?.kind == .swapStop ? 4 : 1)
}
