// Progress, cancellation and the activity log shared by every long task.
import Foundation

public struct LogEntry: Identifiable, Sendable {
    public enum Level: String, Sendable { case info, warn, error, done }
    public let id = UUID()
    public let time: Date
    public let level: Level
    public let text: String
}

public final class Operation: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _done = 0, _total = 0, _item = "", _phase = ""
    public let name: String
    public init(_ name: String = "task") { self.name = name }
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public func cancel() { sync { _cancelled = true } }
    public var cancelled: Bool { sync { _cancelled } }
    public var done: Int { get { sync { _done } } set { sync { _done = newValue } } }
    public var total: Int { get { sync { _total } } set { sync { _total = newValue } } }
    public var item: String { get { sync { _item } } set { sync { _item = newValue } } }
    public var phase: String { get { sync { _phase } } set { sync { _phase = newValue } } }
    public func begin(_ phase: String, _ total: Int = 0) { sync { _phase = phase; _total = total; _done = 0 } }
    public func step(_ item: String) { sync { _done += 1; _item = item } }
    public func check() throws { if cancelled { throw NestoraError(.cancelled, "Cancelled.") } }
}

public final class ActivityLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [LogEntry] = []
    public var onChange: (@Sendable () -> Void)?
    public init() {}
    public func add(_ level: LogEntry.Level, _ text: String) {
        lock.lock()
        items.append(LogEntry(time: Date(), level: level, text: text))
        if items.count > 2000 { items.removeFirst(items.count - 2000) }
        lock.unlock()
        onChange?()
    }
    public var entries: [LogEntry] { lock.lock(); defer { lock.unlock() }; return items }
}
