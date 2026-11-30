import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum GMConnectBlockReason: String, Sendable, Equatable {
    case invalidURL
    case unsupportedScheme
    case loopbackBlocked
    case privateNetworkBlocked
    case connectDomainDenied
    case redirectToBlockedTarget
}

public enum GMConnectDecision: Sendable, Equatable {
    case allowed
    case blocked(GMConnectBlockReason)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

/// Default-deny cross-origin policy for `GM_xmlhttpRequest`:
/// - Enforces `@connect` allowlist for cross-origin requests.
/// - Hard-blocks loopback and RFC 1918/link-local/ULA private IPs via POSIX `inet_pton`
///   unless `isDeveloperMode == true` and `@connect localhost` (or loopback) is explicitly declared.
/// - Re-validates every HTTP redirect hop and disables cookie storage (`httpShouldHandleCookies = false`).
public enum GMConnectPolicy: Sendable {
    public static func evaluate(
        targetURL: URL,
        pageURL: URL?,
        connectDomains: [String],
        isDeveloperMode: Bool = false
    ) -> GMConnectDecision {
        guard let scheme = targetURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return .blocked(.unsupportedScheme)
        }

        guard let rawHost = targetURL.host?.lowercased(), !rawHost.isEmpty else {
            return .blocked(.invalidURL)
        }

        let host = stripIPv6Brackets(rawHost)
        let ipClass = classifyHostAddress(host)

        switch ipClass {
        case .privateOrLinkLocal:
            return .blocked(.privateNetworkBlocked)

        case .loopback:
            let hasExplicitLoopbackConnect = connectDomains.contains { domain in
                let normalized = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return normalized == "localhost" || normalized == "127.0.0.1" || normalized == "::1"
            }
            guard isDeveloperMode && hasExplicitLoopbackConnect else {
                return .blocked(.loopbackBlocked)
            }

        case .publicOrHostname:
            break
        }

        // Same-origin check (scheme + host + port)
        if let pageURL,
           let pageScheme = pageURL.scheme?.lowercased(),
           let pageHost = pageURL.host?.lowercased(),
           pageScheme == scheme,
           stripIPv6Brackets(pageHost) == host,
           (pageURL.port ?? defaultPort(for: pageScheme)) == (targetURL.port ?? defaultPort(for: scheme)) {
            return .allowed
        }

        // Cross-origin: default-deny unless explicitly allowed by @connect
        guard matchesConnectDomains(host: host, connectDomains: connectDomains) else {
            return .blocked(.connectDomainDenied)
        }

        return .allowed
    }

    public static func makeSanitizedURLRequest(
        for url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeoutInterval: TimeInterval = 30
    ) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutInterval)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        return request
    }

    public static func makeEphemeralSessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return config
    }

    // MARK: - @connect Matching

    public static func matchesConnectDomains(host: String, connectDomains: [String]) -> Bool {
        let normalizedHost = stripIPv6Brackets(host).lowercased()
        for rawEntry in connectDomains {
            let entry = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !entry.isEmpty else { continue }
            if entry == "*" {
                return true
            }
            if entry == "self" {
                continue
            }
            if entry.hasPrefix("*.") {
                let base = String(entry.dropFirst(2))
                if normalizedHost == base || normalizedHost.hasSuffix(".\(base)") {
                    return true
                }
            } else if normalizedHost == entry || normalizedHost.hasSuffix(".\(entry)") {
                return true
            }
        }
        return false
    }

    // MARK: - POSIX inet_pton IP Classification

    public enum HostAddressClass: Sendable, Equatable {
        case loopback
        case privateOrLinkLocal
        case publicOrHostname
    }

    public static func classifyHostAddress(_ rawHost: String) -> HostAddressClass {
        let host = stripIPv6Brackets(rawHost).lowercased()
        if host == "localhost" || host.hasSuffix(".localhost") {
            return .loopback
        }

        // Check IPv4 via POSIX inet_pton(AF_INET, ...)
        var ipv4Addr = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &ipv4Addr) }) == 1 {
            let ip = UInt32(bigEndian: ipv4Addr.s_addr)
            return classifyIPv4(ip)
        }

        // Check IPv6 via POSIX inet_pton(AF_INET6, ...)
        var ipv6Addr = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &ipv6Addr) }) == 1 {
            return classifyIPv6(ipv6Addr)
        }

        return .publicOrHostname
    }

    private static func classifyIPv4(_ ip: UInt32) -> HostAddressClass {
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF

        // 127.0.0.0/8 (Loopback)
        if b0 == 127 { return .loopback }
        // 0.0.0.0/8 (Unspecified / "this network")
        if b0 == 0 { return .privateOrLinkLocal }
        // 10.0.0.0/8 (RFC 1918)
        if b0 == 10 { return .privateOrLinkLocal }
        // 172.16.0.0/12 (RFC 1918)
        if b0 == 172 && (16...31).contains(b1) { return .privateOrLinkLocal }
        // 192.168.0.0/16 (RFC 1918)
        if b0 == 192 && b1 == 168 { return .privateOrLinkLocal }
        // 169.254.0.0/16 (Link-Local / Cloud Metadata)
        if b0 == 169 && b1 == 254 { return .privateOrLinkLocal }
        // 100.64.0.0/10 (Carrier-Grade NAT)
        if b0 == 100 && (64...127).contains(b1) { return .privateOrLinkLocal }
        // 224.0.0.0/4 & 240.0.0.0/4 (Multicast / Reserved)
        if b0 >= 224 { return .privateOrLinkLocal }

        return .publicOrHostname
    }

    private static func classifyIPv6(_ addr: in6_addr) -> HostAddressClass {
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return .privateOrLinkLocal }

        // ::1 (Loopback)
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
            return .loopback
        }
        // :: (Unspecified)
        if bytes.allSatisfy({ $0 == 0 }) {
            return .privateOrLinkLocal
        }
        // ::ffff:0:0/96 (IPv4-mapped IPv6)
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let mappedIPv4 = (UInt32(bytes[12]) << 24)
                | (UInt32(bytes[13]) << 16)
                | (UInt32(bytes[14]) << 8)
                | UInt32(bytes[15])
            return classifyIPv4(mappedIPv4)
        }
        // fc00::/7 (Unique Local Address)
        if (bytes[0] & 0xFE) == 0xFC {
            return .privateOrLinkLocal
        }
        // fe80::/10 (Link-Local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
            return .privateOrLinkLocal
        }
        // ff00::/8 (Multicast)
        if bytes[0] == 0xFF {
            return .privateOrLinkLocal
        }

        return .publicOrHostname
    }

    private static func stripIPv6Brackets(_ host: String) -> String {
        if host.hasPrefix("[") && host.hasSuffix("]") {
            return String(host.dropFirst().dropLast())
        }
        return host
    }

    private static func defaultPort(for scheme: String) -> Int {
        scheme == "https" ? 443 : 80
    }
}

/// URLSessionTaskDelegate that re-validates every HTTP redirect hop against `GMConnectPolicy`
/// and enforces `httpShouldHandleCookies = false` on redirected requests.
public final class GMConnectRedirectValidator: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let pageURL: URL?
    private let connectDomains: [String]
    private let isDeveloperMode: Bool

    public init(
        pageURL: URL?,
        connectDomains: [String],
        isDeveloperMode: Bool
    ) {
        self.pageURL = pageURL
        self.connectDomains = connectDomains
        self.isDeveloperMode = isDeveloperMode
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url else {
            completionHandler(nil)
            return
        }
        let decision = GMConnectPolicy.evaluate(
            targetURL: targetURL,
            pageURL: pageURL,
            connectDomains: connectDomains,
            isDeveloperMode: isDeveloperMode
        )
        guard decision.isAllowed else {
            completionHandler(nil)
            return
        }
        var sanitized = request
        sanitized.httpShouldHandleCookies = false
        completionHandler(sanitized)
    }
}
