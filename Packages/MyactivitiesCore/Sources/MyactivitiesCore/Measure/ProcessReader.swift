import Darwin
import Foundation

/// Identifie un processus sans ambiguïté : macOS réutilise les numéros.
public struct ProcessKey: Hashable, Sendable {
    public let pid: pid_t
    /// Date de démarrage en microsecondes. 0 si macOS la refuse (processus d'un autre utilisateur).
    public let start: UInt64
    public init(pid: pid_t, start: UInt64) { self.pid = pid; self.start = start }
}

public struct ProcessSample: Sendable {
    public var key: ProcessKey
    public var parent: pid_t
    public var responsible: pid_t
    public var uid: uid_t
    public var path: String
    /// Calcul cumulé depuis le démarrage, en nanosecondes.
    public var cpu: UInt64?
    public var memory: UInt64?

    public var pid: pid_t { key.pid }
    public var name: String { (path as NSString).lastPathComponent }

    public init(pid: pid_t, start: UInt64 = 0, parent: pid_t = 1, responsible: pid_t? = nil, uid: uid_t = 501, path: String, cpu: UInt64? = 0, memory: UInt64? = 0) {
        key = ProcessKey(pid: pid, start: start)
        self.parent = parent
        self.responsible = responsible ?? pid
        self.uid = uid
        self.path = path
        self.cpu = cpu
        self.memory = memory
    }
}

public final class ProcessReader {
    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t
    /// Fonction non documentée. Si elle disparaît, on se rabat sur le processus parent.
    private let responsibleFunction: ResponsibleFunction? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: ResponsibleFunction.self) }
    private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()
    private var paths: [ProcessKey: String] = [:]
    private var pids = [pid_t](repeating: 0, count: 2048)

    public init() {}

    public func read() -> [ProcessSample] {
        var count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        if Int(count) >= pids.count {
            pids = [pid_t](repeating: 0, count: pids.count * 2)
            count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        }
        var known: [ProcessKey: String] = [:]
        var result: [ProcessSample] = []
        result.reserveCapacity(Int(count))
        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            var short = proc_bsdshortinfo()
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 else { continue }
            let key = ProcessKey(pid: pid, start: Self.startTime(of: pid))
            let path = paths[key] ?? Self.path(of: pid) ?? Self.shortName(short)
            known[key] = path
            var sample = ProcessSample(pid: pid, start: key.start, parent: pid_t(short.pbsi_ppid), responsible: responsibleFunction?(pid) ?? pid_t(short.pbsi_ppid), uid: short.pbsi_uid, path: path, cpu: nil, memory: nil)
            if sample.responsible <= 0 { sample.responsible = pid }
            if let usage = Self.usage(of: pid) {
                // Ces durées sont en « ticks » du processeur, pas en nanosecondes.
                sample.cpu = UInt64(Double(usage.ri_user_time + usage.ri_system_time) * timebase)
                sample.memory = usage.ri_phys_footprint
            }
            result.append(sample)
        }
        paths = known
        return result
    }

    /// Processus des autres utilisateurs, système compris : macOS ne donne leur détail qu'à `ps`.
    public static func readSystem() -> [pid_t: (cpu: UInt64, memory: UInt64)] {
        guard let output = Shell.run("/bin/ps", ["-axo", "pid=,time=,rss="], timeout: 5) else { return [:] }
        var result: [pid_t: (cpu: UInt64, memory: UInt64)] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 3, let pid = pid_t(fields[0]), let seconds = seconds(fields[1]), let rss = UInt64(fields[2]) else { continue }
            result[pid] = (UInt64(seconds * 1e9), rss * 1024)
        }
        return result
    }

    /// « 123:45.67 » ou « 1-02:03:04 ».
    static func seconds(_ text: Substring) -> Double? {
        let parts = text.split(separator: "-")
        guard let clock = parts.last, let days = parts.count == 2 ? Double(parts[0]) : 0 else { return nil }
        var total = 0.0
        for part in clock.split(separator: ":") {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total + days * 86400
    }

    public static func startTime(of pid: pid_t) -> UInt64 {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return 0 }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    static func usage(of pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info : nil
    }

    private static func shortName(_ info: proc_bsdshortinfo) -> String {
        withUnsafeBytes(of: info.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    /// Dossier de travail. Refusé pour les processus des autres utilisateurs.
    public static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// Arguments de lancement, sans les variables d'environnement.
    public static func arguments(of pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let strings = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true)
        // La première chaîne est le chemin de l'exécutable, les arguments suivent.
        return strings.dropFirst().prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
