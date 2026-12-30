import AppKit
import MyactivitiesCore

enum ActionOutcome: Equatable {
    case done
    /// L'app est encore ouverte : elle attend sans doute une réponse, par exemple un enregistrement.
    case waiting
    /// L'app ne répond plus : on peut proposer de forcer.
    case unresponsive
    case failed(String)
}

protocol ActionPerforming {
    func perform(_ action: Action) async -> ActionOutcome
}

/// N'arrête rien : écrit seulement ce qui aurait été fait. Utilisé par défaut dans les versions de développement.
struct DryRunActions: ActionPerforming {
    func perform(_ action: Action) async -> ActionOutcome {
        FileHandle.standardError.write(Data("[essai] \(action)\n".utf8))
        try? await Task.sleep(for: .seconds(1))
        return .done
    }
}

struct LiveActions: ActionPerforming {
    func perform(_ action: Action) async -> ActionOutcome {
        switch action {
        case .quitApp(let app): return await quit(app, force: false)
        case .forceQuit(let app): return await quit(app, force: true)
        case .stopProcesses(let name, let keys): return await stop(keys, name: name)
        case .stopSessions(let keys): return await stop(keys, name: keys.count > 1 ? String(localized: "Une session") : String(localized: "La session"))
        case .stopContainers(let project, let ids):
            let stopped = await Task.detached { ids.filter { DockerClient.stop($0) }.count }.value
            return stopped == ids.count ? .done : .failed(String(localized: "Docker n’a pas arrêté tous les conteneurs de \(project)."))
        case .shutDownSimulators(let ids):
            let done = await Task.detached { ids.filter { Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", $0], timeout: 60) != nil }.count }.value
            return done == ids.count ? .done : .failed(String(localized: "Un simulateur ne s’est pas éteint."))
        case .reveal(let path):
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
            return .done
        case .restart: return restart()
        case .chooseSessions, .chooseSimulators: return .done
        }
    }

    /// macOS réutilise les numéros de processus : on vérifie aussi la date de démarrage.
    private func isSame(_ key: ProcessKey) -> Bool { key.start > 0 && ProcessReader.startTime(of: key.pid) == key.start }

    private func quit(_ reference: AppReference, force: Bool) async -> ActionOutcome {
        guard isSame(reference.key) else { return .done }
        guard let app = NSRunningApplication(processIdentifier: reference.key.pid), app.bundleIdentifier == reference.bundleID || app.bundleURL?.path == reference.bundleID else { return .failed(String(localized: "\(reference.name) ne peut pas être quittée d’ici.")) }
        guard force ? app.forceTerminate() : app.terminate() else { return .failed(String(localized: "\(reference.name) n’a pas accepté la demande.")) }
        for _ in 0..<40 {
            if app.isTerminated { return .done }
            try? await Task.sleep(for: .milliseconds(250))
        }
        if Self.isUnresponsive(reference.key.pid) { return .unresponsive }
        // Sa fenêtre d'enregistrement peut être cachée derrière les autres.
        NSApp.yieldActivation(to: app)
        app.activate()
        return .waiting
    }

    private func stop(_ keys: [ProcessKey], name: String) async -> ActionOutcome {
        for key in keys where isSame(key) { kill(key.pid, SIGTERM) }
        for _ in 0..<40 {
            if !keys.contains(where: isSame) { return .done }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return .failed(String(localized: "\(name) ne s’est pas arrêté."))
    }

    private func restart() -> ActionOutcome {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAERestart), targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do { try event.sendEvent(options: .noReply, timeout: 10); return .done } catch { return .failed(String(localized: "macOS a refusé la demande. Le redémarrage reste possible depuis le menu Pomme.")) }
    }

    private typealias ConnectionFunction = @convention(c) () -> Int32
    private typealias UnresponsiveFunction = @convention(c) (Int32, UnsafeRawPointer) -> Bool
    private typealias SerialFunction = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus

    /// Fonction non documentée, celle du Moniteur d'activité. Absente, on ne propose jamais de forcer.
    static func isUnresponsive(_ pid: pid_t) -> Bool {
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(all, "CGSMainConnectionID"), let check = dlsym(all, "CGSEventIsAppUnresponsive"), let serial = dlsym(all, "GetProcessForPID") else { return false }
        var number = (UInt32(0), UInt32(0))
        guard unsafeBitCast(serial, to: SerialFunction.self)(pid, &number) == noErr else { return false }
        return unsafeBitCast(check, to: UnresponsiveFunction.self)(unsafeBitCast(connection, to: ConnectionFunction.self)(), &number)
    }
}
