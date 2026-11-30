import Foundation
import Darwin

enum NetworkScanner {
    /// Adresse IPv4 de l'iPhone sur le Wi-Fi (en0) ou le partage de connexion (bridge100).
    static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var found: [String: String] = [:]
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            guard name == "en0" || name.hasPrefix("bridge") else { continue }
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                           &hostBuffer, socklen_t(hostBuffer.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                found[name] = String(cString: hostBuffer)
            }
        }
        return found["en0"] ?? found.first(where: { $0.key.hasPrefix("bridge") })?.value
    }

    /// Interroge toutes les adresses du sous-réseau /24 à la recherche du serveur SlideRemote.
    static func scan(port: Int) async -> [FoundServer] {
        guard let ownIP = localIPv4() else { return [] }
        let parts = ownIP.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let prefix = parts[0...2].joined(separator: ".")

        return await withTaskGroup(of: FoundServer?.self) { group in
            for i in 1...254 {
                let host = "\(prefix).\(i)"
                if host == ownIP { continue }
                group.addTask {
                    let client = APIClient(host: host, port: port, pin: "")
                    guard let info = try? await client.info(timeout: 2) else { return nil }
                    return FoundServer(host: host, name: info.host)
                }
            }
            var results: [FoundServer] = []
            for await result in group {
                if let result { results.append(result) }
            }
            return results.sorted { $0.host.localizedStandardCompare($1.host) == .orderedAscending }
        }
    }
}
