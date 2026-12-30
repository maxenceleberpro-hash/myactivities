import Darwin
import Foundation
import IOKit

public struct SystemSample: Sendable {
    /// Part de la puce occupée depuis la mesure précédente, de 0 à 1.
    public var cpu: Double
    public var gpu: Double?
    /// 1 : normale, 2 : élevée, 4 : critique (valeurs de macOS).
    public var pressure: Int
    /// Échanges entre la mémoire et le disque, en octets par seconde.
    public var swapRate: Double
    public var free: UInt64
    public var total: UInt64
    /// macOS ralentit la puce parce qu'elle chauffe.
    public var throttled: Bool

    public init(cpu: Double = 0.1, gpu: Double? = nil, pressure: Int = 1, swapRate: Double = 0, free: UInt64 = 100_000_000_000, total: UInt64 = 494_000_000_000, throttled: Bool = false) {
        self.cpu = cpu; self.gpu = gpu; self.pressure = pressure; self.swapRate = swapRate
        self.free = free; self.total = total; self.throttled = throttled
    }
}

public final class SystemReader {
    public static let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
    private let host = mach_host_self()
    private var ticks: (busy: Double, total: Double)?
    private var swapped: (bytes: Double, at: Double)?

    public init() {}

    public func read() -> SystemSample {
        let (free, total) = disk()
        return SystemSample(cpu: cpu(), gpu: gpu(), pressure: pressure(), swapRate: swapRate(), free: free, total: total,
                            throttled: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

    private func cpu() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return 0 }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = Double(user) + Double(system) + Double(nice), all = busy + Double(idle)
        defer { ticks = (busy, all) }
        guard let previous = ticks, all > previous.total else { return 0 }
        return min(max((busy - previous.busy) / (all - previous.total), 0), 1)
    }

    /// Donnée non documentée : nil si elle disparaît, et la charge graphique n'est plus prise en compte.
    private func gpu() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let statistics = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
            if let value = statistics?["Device Utilization %"] as? NSNumber { best = max(best ?? 0, value.doubleValue / 100) }
        }
        return best
    }

    private func pressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
    }

    private func swapRate() -> Double {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return 0 }
        let bytes = Double(info.swapins + info.swapouts) * Double(getpagesize()), now = ProcessInfo.processInfo.systemUptime
        defer { swapped = (bytes, now) }
        guard let previous = swapped, now > previous.at else { return 0 }
        return max(bytes - previous.bytes, 0) / (now - previous.at)
    }

    /// Espace réellement libre, sans l'espace que macOS pourrait purger.
    private func disk() -> (UInt64, UInt64) {
        var info = statfs()
        guard statfs("/System/Volumes/Data", &info) == 0 || statfs("/", &info) == 0 else { return (0, 0) }
        return (UInt64(info.f_bavail) * UInt64(info.f_bsize), info.f_blocks * UInt64(info.f_bsize))
    }

    public static func bootDate() -> Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(time.tv_sec))
    }
}
