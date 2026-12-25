// Watches used swap while a local model runs. Warns early, stops before the Mac starts to struggle.
import Foundation

public final class SwapGuard {
    public enum State: String { case off, ok, warn, stop }
    public static func usedMB() -> Double? {
        if let sim = ProcessInfo.processInfo.environment["NESTORA_SWAP_SIM"] { return FS.text(sim).flatMap { Double($0.trimmed) } }
        #if os(macOS)
        var x = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &x, &n, nil, 0) == 0 ? Double(x.xsu_used) / 1_048_576 : nil
        #else
        return nil
        #endif
    }
    public static func validate(warn: Double, stop: Double) throws {
        if warn < 0 || stop < 0 { throw NestoraError(.invalid, "Swap limits are MB of growth: 0 (off) or a positive number, for example warn 512, stop 1024.") }
        if warn > 0, stop > 0, stop < warn { throw NestoraError(.invalid, "The stop limit must be at least the warn limit.") }
    }
    public let warnMB: Double, stopMB: Double, baseline: Double?
    private let reader: () -> Double?
    public private(set) var last: Double, peak: Double, warned = false
    public init(warnMB: Double = 512, stopMB: Double = 1024, reader: @escaping () -> Double? = SwapGuard.usedMB) {
        self.warnMB = warnMB; self.stopMB = stopMB; self.reader = reader
        baseline = warnMB > 0 || stopMB > 0 ? reader() : nil
        last = baseline ?? 0; peak = last
    }
    public convenience init(settings s: Settings) {
        let on = s["swap.enabled"].flag ?? true
        self.init(warnMB: on ? s["swap.warn_mb"].num ?? 512 : 0, stopMB: on ? s["swap.stop_mb"].num ?? 1024 : 0)
    }
    public var growth: Double { baseline.map { max(0, last - $0) } ?? 0 }
    public func check() -> State {
        guard baseline != nil else { return .off }
        guard let u = reader() else { return .ok }
        last = u; peak = max(peak, u)
        if stopMB > 0, growth >= stopMB { return .stop }
        if warnMB > 0, growth >= warnMB, !warned { warned = true; return .warn }
        return .ok
    }
}
