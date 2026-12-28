// Progress, cancellation and the activity log shared by every long task.
import Foundation

public struct LogEntry: Identifiable, Sendable {
    public enum Level: String, Sendable { case info, warn, error, done }
    public let id = UUID()
    public let time: Date
    public let level: Level
    public let text: String
}

public struct ProgressSnapshot: Equatable, Sendable {
    public let name: String
    public let phase: String
    public let done: Int
    public let total: Int
    public let item: String
    public init(name: String = "", phase: String = "", done: Int = 0, total: Int = 0, item: String = "") {
        self.name = name; self.phase = phase; self.done = done; self.total = total; self.item = item
    }
    public var summary: String {
        let label = phase.isEmpty ? name : phase
        return total > 0 ? "\(label) \(min(100, done * 100 / max(1, total)))%" : label
    }
}

public final class Operation: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _done = 0, _total = 0, _item = "", _phase = ""
    private var _lastEmit: TimeInterval = 0
    public var minEmitInterval: TimeInterval = 0.25
    public var onProgress: (@Sendable (ProgressSnapshot) -> Void)?
    public let name: String
    public init(_ name: String = "task") { self.name = name }
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private func emit(force: Bool = false) {
        let snap: ProgressSnapshot?
        let cb: (@Sendable (ProgressSnapshot) -> Void)?
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        if let handler = onProgress, force || now - _lastEmit >= minEmitInterval || (_total > 0 && _done >= _total) {
            _lastEmit = now
            snap = ProgressSnapshot(name: name, phase: _phase, done: _done, total: _total, item: _item)
            cb = handler
        } else {
            snap = nil
            cb = nil
        }
        lock.unlock()
        if let cb, let snap { cb(snap) }
    }
    public var snapshot: ProgressSnapshot {
        sync { ProgressSnapshot(name: name, phase: _phase, done: _done, total: _total, item: _item) }
    }
    public func cancel() { sync { _cancelled = true } }
    public var cancelled: Bool { sync { _cancelled } }
    public var done: Int { get { sync { _done } } set { sync { _done = newValue }; emit() } }
    public var total: Int { get { sync { _total } } set { sync { _total = newValue }; emit(force: true) } }
    public var item: String { get { sync { _item } } set { sync { _item = newValue }; emit() } }
    public var phase: String { get { sync { _phase } } set { sync { _phase = newValue }; emit(force: true) } }
    public func begin(_ phase: String, _ total: Int = 0) { sync { _phase = phase; _total = total; _done = 0 }; emit(force: true) }
    public func step(_ item: String) { sync { _done += 1; _item = item }; emit() }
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
