import Darwin
import Foundation

public struct Container: Sendable, Equatable {
    public var id: String
    public var name: String
    /// Projet Compose, ou nom du conteneur s'il est seul.
    public var project: String
    public var ports: Set<UInt16>
    public var memory: UInt64
    /// Octets échangés sur le réseau depuis le démarrage.
    public var traffic: UInt64
    public init(id: String, name: String, project: String, ports: Set<UInt16> = [], memory: UInt64 = 0, traffic: UInt64 = 0) {
        self.id = id; self.name = name; self.project = project; self.ports = ports; self.memory = memory; self.traffic = traffic
    }
}

public enum DockerState: Sendable, Equatable {
    case absent
    /// Docker tourne mais ne répond pas. À ne jamais confondre avec « aucun conteneur ».
    case unavailable
    case running([Container])

    public var containers: [Container] { if case .running(let list) = self { list } else { [] } }
}

/// Parle directement au canal local de Docker : la commande `docker` peut être introuvable depuis une app.
public enum DockerClient {
    public static let socketPath = NSHomeDirectory() + "/.docker/run/docker.sock"

    public static func containers(socketPath: String = socketPath) -> [Container]? {
        guard let data = request("GET", "/containers/json", socketPath: socketPath, timeout: 4),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { entry in
            guard let id = entry["Id"] as? String else { return nil }
            let labels = entry["Labels"] as? [String: String] ?? [:]
            let name = ((entry["Names"] as? [String])?.first ?? id).trimmingCharacters(in: ["/"])
            let ports = (entry["Ports"] as? [[String: Any]] ?? []).compactMap { ($0["PublicPort"] as? Int).flatMap(UInt16.init(exactly:)) }
            var container = Container(id: id, name: name, project: labels["com.docker.compose.project"] ?? name, ports: Set(ports))
            if let data = request("GET", "/containers/\(id)/stats?stream=false&one-shot=true", socketPath: socketPath, timeout: 4),
               let stats = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let memory = stats["memory_stats"] as? [String: Any] ?? [:]
                let used = (memory["usage"] as? NSNumber)?.uint64Value ?? 0
                let cache = ((memory["stats"] as? [String: Any])?["inactive_file"] as? NSNumber)?.uint64Value ?? 0
                container.memory = used > cache ? used - cache : used
                container.traffic = (stats["networks"] as? [String: [String: Any]] ?? [:]).values.reduce(0) {
                    $0 + (($1["rx_bytes"] as? NSNumber)?.uint64Value ?? 0) + (($1["tx_bytes"] as? NSNumber)?.uint64Value ?? 0)
                }
            }
            return container
        }
    }

    public static func stop(_ id: String, socketPath: String = socketPath) -> Bool {
        request("POST", "/containers/\(id)/stop?t=10", socketPath: socketPath, timeout: 25) != nil
    }

    /// HTTP 1.0 : Docker répond d'un bloc et ferme la connexion.
    static func request(_ method: String, _ path: String, socketPath: String, timeout: Int) -> Data? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        let message = Array("\(method) \(path) HTTP/1.0\r\nHost: docker\r\nContent-Length: 0\r\n\r\n".utf8)
        guard send(descriptor, message, message.count, 0) == message.count else { return nil }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(descriptor, &buffer, buffer.count, 0)
            if count < 0 { return nil }
            if count == 0 { break }
            response.append(contentsOf: buffer.prefix(count))
        }
        guard let separator = response.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let status = String(decoding: response.prefix(16), as: UTF8.self).split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        // 304 : le conteneur était déjà arrêté.
        return (200..<300).contains(status) || status == 304 ? response[separator.upperBound...] : nil
    }
}
