import Darwin

public struct PortUse: Sendable, Equatable {
    public var listening: Set<UInt16> = []
    /// Connexions ouvertes, par port local.
    public var established: [UInt16: Int] = [:]
    public init(listening: Set<UInt16> = [], established: [UInt16: Int] = [:]) { self.listening = listening; self.established = established }
}

public enum Sockets {
    /// Ports TCP d'un processus. Limité aux processus de l'utilisateur.
    public static func read(pid: pid_t) -> PortUse {
        var use = PortUse()
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return use }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
        let read = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * MemoryLayout<proc_fdinfo>.stride))
        for descriptor in descriptors.prefix(Int(max(read, 0)) / MemoryLayout<proc_fdinfo>.stride) where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, Int32(MemoryLayout<socket_fdinfo>.size)) > 0, info.psi.soi_kind == SOCKINFO_TCP else { continue }
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport))
            switch info.psi.soi_proto.pri_tcp.tcpsi_state {
            case TSI_S_LISTEN: use.listening.insert(port)
            case TSI_S_ESTABLISHED: use.established[port, default: 0] += 1
            default: break
            }
        }
        return use
    }
}
