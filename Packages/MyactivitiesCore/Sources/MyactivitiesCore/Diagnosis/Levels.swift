import Foundation

public enum Level: Int, Sendable, Comparable {
    case normal = 1, sustained, critical
    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

public enum Resource: String, Sendable, CaseIterable { case cpu, memory, storage }

/// Seuils expliqués dans docs/ARCHITECTURE.md. À ajuster à l'usage.
public enum Thresholds {
    public static let cpu = (sustained: 0.60, critical: 0.80)
    public static let gpu = (sustained: 0.70, critical: 0.90)
    public static let window = 60.0
    /// Part des mesures de la minute qui doivent dépasser le seuil : une pointe de 10 s n'en fait que 17 %.
    public static let share = 0.8
    /// Marge sous le seuil avant de redescendre, pour éviter les allers-retours.
    public static let margin = 0.05
    public static let swapRate = 5_000_000.0
    public static let storage = (sustained: UInt64(50_000_000_000), critical: UInt64(25_000_000_000))
    public static let restartGain = UInt64(10_000_000_000)
    public static let appIdle = 2 * 3600.0
    public static let simulatorIdle = 1800.0
    public static let serviceIdle = 3600.0
    /// Âge à partir duquel un processus sans programme d'origine est considéré comme oublié.
    public static let detachedAge = 10 * 60.0
    public static let sessionIdle = 20 * 60.0
    /// En dessous de cette part de la puce, un élément ne calcule presque pas.
    public static let quiet = 0.01
    /// Part de la puce à partir de laquelle un arrêt soulage vraiment.
    public static let usefulCPU = 0.05
    public static let usefulMemory = UInt64(150 << 20)
}

/// Niveau d'une charge qui varie vite. Monte si elle dure une minute, redescend dès qu'elle retombe.
public struct LoadMeter: Sendable {
    private let limits: (sustained: Double, critical: Double)
    private var samples: [(at: Double, value: Double)] = []
    public private(set) var level = Level.normal

    public init(limits: (sustained: Double, critical: Double)) { self.limits = limits }

    /// Moyenne des 20 dernières secondes : c'est la valeur affichée.
    public var value: Double {
        guard let last = samples.last else { return 0 }
        let recent = samples.filter { $0.at > last.at - 20 }
        return recent.map(\.value).reduce(0, +) / Double(recent.count)
    }

    /// Assez de mesures pour affirmer qu'une charge dure. Avant, le niveau « normal » ne prouve rien.
    public var isConclusive: Bool {
        guard let first = samples.first, let last = samples.last else { return false }
        return last.at - first.at >= Thresholds.window - 5
    }

    public mutating func add(_ value: Double, at time: Double) {
        samples.append((time, value))
        samples.removeAll { $0.at <= time - Thresholds.window - 2.5 }
        if lasts(limits.critical) || (level == .critical && holds(limits.critical)) {
            level = .critical
        } else if lasts(limits.sustained) || (level >= .sustained && holds(limits.sustained)) {
            level = .sustained
        } else {
            level = .normal
        }
    }

    private func holds(_ limit: Double) -> Bool { value >= limit - Thresholds.margin }

    private func lasts(_ limit: Double) -> Bool {
        guard let first = samples.first, let last = samples.last, last.at - first.at >= Thresholds.window - 5, holds(limit) else { return false }
        return Double(samples.count { $0.value >= limit }) >= Thresholds.share * Double(samples.count)
    }
}

/// Réunit les mesures du système et en déduit les trois niveaux.
public struct LevelTracker: Sendable {
    public private(set) var cpu = LoadMeter(limits: Thresholds.cpu)
    public private(set) var gpu = LoadMeter(limits: Thresholds.gpu)
    private var swap = LoadMeter(limits: (Thresholds.swapRate, .infinity))
    private var pressures: [Int] = []
    public private(set) var storage = Level.normal
    public private(set) var last = SystemSample()

    public init() {}

    public var isMeasured: Bool { !pressures.isEmpty }

    public mutating func add(_ sample: SystemSample, at time: Double) {
        last = sample
        cpu.add(sample.cpu, at: time)
        if let load = sample.gpu { gpu.add(load, at: time) }
        swap.add(sample.swapRate, at: time)
        pressures = (pressures + [sample.pressure]).suffix(2)
        storage = Self.storageLevel(free: sample.free, previous: storage)
    }

    /// Vrai si la charge graphique dépasse celle du processeur en niveau.
    public var gpuLeads: Bool { gpu.level > cpu.level && !last.throttled }
    public var cpuLevel: Level { last.throttled ? .critical : max(cpu.level, gpu.level) }

    public var memoryLevel: Level {
        // Deux mesures de suite, pour ignorer un passage bref.
        let pressure = pressures.min() ?? 1
        if pressure >= 4 { return .critical }
        return pressure >= 2 || swap.level >= .sustained ? .sustained : .normal
    }

    static func storageLevel(free: UInt64, previous: Level) -> Level {
        let margin = UInt64(1_000_000_000)
        func below(_ limit: UInt64, _ level: Level) -> Bool { free < (previous >= level ? limit + margin : limit) }
        return below(Thresholds.storage.critical, .critical) ? .critical : below(Thresholds.storage.sustained, .sustained) ? .sustained : .normal
    }
}

/// Calcul de chaque processus sur une courte fenêtre, en part de la puce entière.
struct CPUHistory: Sendable {
    private var samples: [ProcessKey: [(at: Double, cpu: UInt64)]] = [:]
    static let window = 20.0

    mutating func add(_ key: ProcessKey, _ cpu: UInt64, at time: Double) {
        var list = samples[key] ?? []
        if let last = list.last, last.at >= time || last.cpu > cpu { list = [] }
        list.append((time, cpu))
        // On garde une seule mesure plus vieille que la fenêtre, comme point de départ.
        while list.count > 2, list[1].at <= time - Self.window { list.removeFirst() }
        samples[key] = list
    }

    func has(_ key: ProcessKey) -> Bool { samples[key] != nil }

    mutating func keep(_ keys: Set<ProcessKey>) { samples = samples.filter { keys.contains($0.key) } }

    func share(_ key: ProcessKey, cores: Double) -> Double {
        guard let list = samples[key], let first = list.first, let last = list.last, last.at > first.at else { return 0 }
        return Double(last.cpu - first.cpu) / 1e9 / (last.at - first.at) / cores
    }
}
