import Foundation

/// Un Mac imaginaire, pour la documentation et les essais : `myactivities status --demo`.
/// Une vraie mesure montrerait les projets ouverts au moment de la capture.
extension Snapshot {
    public static func demo(observed: Double, now: Date = Date()) -> Snapshot {
        let mb = UInt64(1 << 20), conclusive = observed >= 60
        func session(_ number: Int, _ name: String, _ project: String, _ cpu: Double, _ memory: UInt64, idle: Double? = nil, hosts: [String]? = nil) -> Element {
            Element(id: "session:\(number)", kind: "claude_session", name: name, project: project, cpu: cpu, memoryBytes: memory * mb, processCount: 3,
                    state: idle == nil ? "working" : idle! >= Thresholds.sessionIdle ? "inactive" : "waiting", idleSeconds: idle, parent: "app:com.anthropic.claudefordesktop", hosts: hosts, canStop: true)
        }
        let items = [
            session(4101, "Checkout redesign", "Atlas", 0.24, 640, hosts: ["server:Atlas:3000"]),
            Element(id: "build", kind: "build", name: "Build tools", cpu: 0.21, memoryBytes: 1_480 * mb, processCount: 9, canStop: false, about: "Xcode and developer tools."),
            Element(id: "system:file_sync", kind: "macos", name: "File sync", cpu: 0.13, memoryBytes: 310 * mb, processCount: 4, canStop: false, protectedBecause: "macos", about: "iCloud Drive and other cloud storage."),
            Element(id: "simulator:A", kind: "simulator", name: "iPhone 18 Pro", cpu: 0.09, memoryBytes: 2_048 * mb, processCount: 209, canStop: true, about: "iOS"),
            Element(id: "app:com.anthropic.claudefordesktop", kind: "app", name: "Claude", cpu: 0.07, memoryBytes: 1_900 * mb, processCount: 8, state: "frontmost", hosts: ["server:Atlas:3000", "session:4101", "session:4102", "session:4103"], canStop: false, protectedBecause: "frontmost"),
            Element(id: "server:Atlas:3000", kind: "dev_server", name: "Atlas", project: "Atlas", cpu: 0.03, memoryBytes: 130 * mb, processCount: 2, port: 3000, runtime: "node", connections: 4, parent: "session:4101", canStop: true),
            Element(id: "app:com.docker.docker", kind: "app", name: "Docker", cpu: 0.02, memoryBytes: 3_680 * mb, processCount: 6, state: "open", canStop: true),
            session(4102, "Fix flaky tests", "Nimbus", 0.004, 520, idle: 5_400),
            session(4103, "Release notes", "Lumen", 0.002, 410, idle: 2_700),
            Element(id: "app:com.google.Chrome", kind: "app", name: "Google Chrome", cpu: 0.001, memoryBytes: 1_020 * mb, processCount: 14, state: "open", canStop: true),
        ]
        return Snapshot(demo: true, date: now, observedSeconds: observed,
                        verdict: .init(level: conclusive ? .critical : .undetermined, cause: conclusive ? "cpu" : nil, complete: conclusive),
                        cpu: .init(usage: 0.86, gpuUsage: 0.12, level: conclusive ? .critical : .undetermined, thermallyThrottled: false),
                        memory: .init(pressure: .normal, swapBytesPerSecond: 0, level: .normal),
                        storage: .init(freeBytes: 71_000_000_000, totalBytes: 494_000_000_000, level: .normal, temporaryBytes: 31_000_000_000, simulatorBytes: 60_000_000_000, derivedDataBytes: 12_000_000_000, measuredAt: now.addingTimeInterval(-3_600)),
                        docker: .init(state: "running", projects: [.init(name: "atlas", containers: ["atlas-db"], memoryBytes: 150 * mb, connections: 14), .init(name: "shop-demo", containers: ["api", "cache", "web"], memoryBytes: 930 * mb, connections: 0)]),
                        pendingMacOSUpdate: nil, items: items)
    }
}

extension UsageHistory {
    public static func demo(_ period: JournalPeriod, order: Snapshot.Order = .cpu, limit: Int = 20) -> UsageHistory {
        let mb = UInt64(1 << 20)
        func entry(_ id: String, _ kind: String, _ name: String, _ cpu: Double, _ memory: UInt64, front: Double = 0, working: Double = 0, unused: Bool? = false) -> Entry {
            Entry(id: id, kind: kind, name: name, cpuSeconds: cpu, averageMemoryBytes: memory * mb, seenSeconds: 22_000, frontmostSeconds: front, workingSeconds: working, unused: unused)
        }
        let all = [
            entry("session:Atlas", "claude_session", "Atlas", 7_920, 840, working: 4_200),
            entry("app:/Applications/Claude.app", "app", "Claude", 3_480, 1_900, front: 11_100),
            entry("system:display", "macos", "WindowServer", 3_240, 61, unused: nil),
            entry("app:/Applications/Docker.app", "app", "Docker", 1_260, 3_680, unused: true),
            entry("app:/Applications/Google Chrome.app", "app", "Google Chrome", 640, 1_020, front: 900),
            entry("detached:Google Chrome (headless)", "orphan", "Google Chrome (headless)", 420, 206, unused: true),
        ]
        let sorted = order == .cpu ? all : all.sorted { $0.averageMemoryBytes > $1.averageMemoryBytes }
        return UsageHistory(demo: true, period: period.rawValue, measuredSeconds: 22_300, totalCPUSeconds: 21_000, entries: Array(sorted.prefix(max(limit, 0))))
    }
}
