import Testing
@testable import MyactivitiesCore

private func feed(_ tracker: inout LevelTracker, _ sample: SystemSample, seconds: Double, from start: inout Double) {
    let end = start + seconds
    while start < end { tracker.add(sample, at: start); start += 5 }
}

@Suite struct LevelTests {
    @Test func sustainedLoadBecomesCriticalAfterOneMinute() {
        var tracker = LevelTracker(), time = 0.0
        feed(&tracker, SystemSample(cpu: 0.2), seconds: 120, from: &time)
        feed(&tracker, SystemSample(cpu: 0.95), seconds: 30, from: &time)
        #expect(tracker.cpuLevel == .normal)
        feed(&tracker, SystemSample(cpu: 0.95), seconds: 40, from: &time)
        #expect(tracker.cpuLevel == .critical)
        feed(&tracker, SystemSample(cpu: 0.2), seconds: 25, from: &time)
        #expect(tracker.cpuLevel == .normal)
    }

    @Test(arguments: [0.1, 0.3, 0.55]) func tenSecondPeakIsIgnored(base: Double) {
        var tracker = LevelTracker(), time = 0.0
        feed(&tracker, SystemSample(cpu: base), seconds: 120, from: &time)
        for _ in 0..<2 { tracker.add(SystemSample(cpu: 1), at: time); time += 5; #expect(tracker.cpuLevel == .normal) }
        for _ in 0..<12 { tracker.add(SystemSample(cpu: base), at: time); time += 5; #expect(tracker.cpuLevel == .normal) }
    }

    @Test func oscillationAroundTheLimitDoesNotFlicker() {
        var tracker = LevelTracker(), time = 0.0
        feed(&tracker, SystemSample(cpu: 0.85), seconds: 70, from: &time)
        for step in 0..<20 { tracker.add(SystemSample(cpu: step.isMultiple(of: 2) ? 0.78 : 0.82), at: time); time += 5; #expect(tracker.cpuLevel == .critical) }
    }

    @Test func graphicsLeadOnlyWhenHigher() {
        var tracker = LevelTracker(), time = 0.0
        feed(&tracker, SystemSample(cpu: 0.2, gpu: 0.95), seconds: 70, from: &time)
        #expect(tracker.cpuLevel == .critical && tracker.gpuLeads)
    }

    @Test func heatIsCriticalAtOnce() {
        var tracker = LevelTracker()
        tracker.add(SystemSample(cpu: 0.3, throttled: true), at: 0)
        #expect(tracker.cpuLevel == .critical)
    }

    @Test func memoryFollowsMacOSPressure() {
        var tracker = LevelTracker(), time = 0.0
        for (pressure, level) in [(1, Level.normal), (2, .sustained), (4, .critical), (1, .normal)] {
            feed(&tracker, SystemSample(pressure: pressure), seconds: 10, from: &time)
            #expect(tracker.memoryLevel == level)
        }
        // Une seule mesure élevée ne suffit pas.
        tracker.add(SystemSample(pressure: 4), at: time)
        #expect(tracker.memoryLevel == .normal)
    }

    @Test func continuousSwappingIsSustained() {
        var tracker = LevelTracker(), time = 0.0
        feed(&tracker, SystemSample(swapRate: 40_000_000), seconds: 70, from: &time)
        #expect(tracker.memoryLevel == .sustained)
    }

    @Test func storageThresholds() {
        var tracker = LevelTracker()
        for (free, level) in [(51, Level.normal), (49, .sustained), (24, .critical), (25, .critical), (27, .sustained), (52, .normal)] {
            tracker.add(SystemSample(free: UInt64(free) * 1_000_000_000), at: 0)
            #expect(tracker.storage == level, "\(free) Go")
        }
    }

    @Test func shareIsAPartOfTheWholeChip() {
        var history = CPUHistory()
        let key = ProcessKey(pid: 1, start: 1)
        history.add(key, 0, at: 0)
        history.add(key, 8_000_000_000, at: 10)
        // 8 s de calcul en 10 s, sur 8 cœurs : 10 % de la puce.
        #expect(abs(history.share(key, cores: 8) - 0.1) < 0.001)
    }
}
