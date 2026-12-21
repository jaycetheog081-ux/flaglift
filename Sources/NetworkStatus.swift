import Foundation
import Darwin

/// Detects network interfaces (loopback tunnel, Wi-Fi) and builds the host list
/// handed to AirliftFFI's RSD connector.
enum NetworkStatus {
    struct Interface {
        let name: String
        let ipv4: String
        let netmask: String?
    }

    static func interfaces() -> [Interface] {
        var result: [Interface] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard let ipv4 = numericHost(addr) else { continue }
            let mask = current.pointee.ifa_netmask.flatMap(numericHost)
            result.append(Interface(name: name, ipv4: ipv4, netmask: mask))
        }
        return result
    }

    private static func numericHost(_ addr: UnsafeMutablePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard getnameinfo(addr, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
            return nil
        }
        return String(cString: host)
    }

    static func isTunnelInterface(_ name: String) -> Bool {
        name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("tap") || name.hasPrefix("ppp")
    }

    private static func ipv4Value(_ ip: String) -> UInt32? {
        let octets = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var value: UInt32 = 0
        for octet in octets {
            guard let byte = UInt8(octet) else { return nil }
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    private static func subnet(_ interface: Interface, contains target: UInt32) -> Bool {
        guard let address = ipv4Value(interface.ipv4) else { return false }
        guard let mask = interface.netmask.flatMap(ipv4Value), mask != 0 else {
            return (address & 0xFFFF_FF00) == (target & 0xFFFF_FF00)
        }
        return (address & mask) == (target & mask)
    }

    private static func isTunnelUp(interfaces: [Interface], deviceIP: String) -> Bool {
        if interfaces.contains(where: { isTunnelInterface($0.name) }) {
            return true
        }
        guard let target = ipv4Value(deviceIP) else { return false }
        return interfaces.contains { isTunnelInterface($0.name) && subnet($0, contains: target) }
    }

    /// (vpnUp, wifiUp, detail) for UI status.
    static func summarize(deviceIP: String) -> (vpn: Bool, wifi: Bool, detail: String) {
        let interfaces = interfaces()
        let vpn = isTunnelUp(interfaces: interfaces, deviceIP: deviceIP)
        let wifi = interfaces.contains { $0.name == "en0" }
        let detail = interfaces.map { "\($0.name)=\($0.ipv4)" }.joined(separator: ", ")
        return (vpn, wifi, detail)
    }

    /// Local interface addresses used as extra RSD multihost candidates.
    /// Wi-Fi (en0) first; tunnel and loopback interfaces are not candidates.
    static func tunnelHostCandidates() -> [String] {
        let interfaces = interfaces().filter {
            !isTunnelInterface($0.name) && !$0.ipv4.hasPrefix("127.")
        }
        return (interfaces.filter { $0.name == "en0" } + interfaces.filter { $0.name != "en0" })
            .map(\.ipv4)
    }
}
