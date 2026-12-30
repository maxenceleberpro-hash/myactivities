import CoreAudio
import Foundation
import IOKit.pwr_mgt

/// Processus qu'il ne faut pas proposer à l'arrêt : son, micro, veille empêchée.
public struct Occupation: Sendable, Equatable {
    public var audio: Set<pid_t> = []
    public var awake: Set<pid_t> = []
    /// Spotlight a déclaré une tâche de fond à macOS.
    public var spotlightTask = false
    public init(audio: Set<pid_t> = [], awake: Set<pid_t> = [], spotlightTask: Bool = false) { self.audio = audio; self.awake = awake; self.spotlightTask = spotlightTask }

    public static func read() -> Occupation {
        var result = Occupation()
        var unmanaged: Unmanaged<CFDictionary>?
        if IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess, let all = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] {
            let blocking: Set<String> = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion", "PreventSystemSleep"]
            for (pid, assertions) in all {
                for assertion in assertions {
                    if (assertion["AssertName"] as? String)?.hasPrefix("com.apple.metadata.mds") == true { result.spotlightTask = true }
                    guard let type = assertion["AssertType"] as? String, blocking.contains(type) else { continue }
                    result.awake.insert(pid.int32Value)
                    // coreaudiod déclare la lecture au nom de l'app qui joue du son.
                    if let owner = assertion["AssertionOnBehalfOfPID"] as? NSNumber { result.awake.insert(owner.int32Value) }
                }
            }
        }
        for object in objects() where flag(object, kAudioProcessPropertyIsRunningOutput) || flag(object, kAudioProcessPropertyIsRunningInput) {
            if let pid: pid_t = value(object, kAudioProcessPropertyPID, 0) { result.audio.insert(pid) }
        }
        return result
    }

    private static func objects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr ? list : []
    }

    private static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool { (value(object, selector, UInt32(0)) ?? 0) != 0 }

    private static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr ? result : nil
    }
}
