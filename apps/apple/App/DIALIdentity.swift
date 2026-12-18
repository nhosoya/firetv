import Foundation
import CryptoKit
import Darwin

// The location is an untrusted hint. Only the verified peer may supply a
// description. Never follow redirects, use system proxies or forward credentials.
struct DIALIdentity: Sendable {
    enum Failure: Error { case unavailable, mismatch }
    var lookup: @Sendable (String, DIALBinding) async throws -> Void
    var learn: @Sendable (String) async throws -> DIALBinding
    var persist: @MainActor (String, RemoteCredential, DIALBinding) throws -> Void

    static let live = DIALIdentity(lookup: { host, binding in
        try await verify(host, binding)
    }, learn: { host in
        let binding = try await notification(host)
        try await verify(host, binding)
        return binding
    }, persist: { host, credential, binding in
        guard var current = try RemoteKeychain.load(host),
              current == credential, current.dial == nil || current.dial?.digest == binding.digest
        else { throw Failure.mismatch }
        current.dial = binding
        try RemoteKeychain.save(current, for: host)
    })

    enum Decision: Sendable { case verified, fallback, refreshLocation }
    private enum Check: Sendable { case dial, https, unavailable, mismatch, deadline }

    // Readers may take time to unwind after cancellation. Only this consumer
    // can authorize the session. Never make ADB wait for a late network read.
    func authenticate(_ host: String, binding: DIALBinding, remote: HTTPSRemote) async throws -> Decision {
        let (events, sender) = AsyncStream<Check>.makeStream()
        let timer = Task {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            sender.yield(.deadline)
        }
        let description = Task {
            do {
                try await lookup(host, binding)
                sender.yield(.dial)
            } catch Failure.mismatch { sender.yield(.mismatch) }
            catch { sender.yield(.unavailable) }
        }
        let status = Task {
            do {
                try await remote.check()
                sender.yield(.https)
            } catch HTTPSFailure.certificate { sender.yield(.mismatch) }
            catch { sender.yield(.unavailable) }
        }
        defer {
            sender.finish()
            timer.cancel()
            description.cancel()
            status.cancel()
        }
        var matchedDIAL = false
        var matchedHTTPS = false
        var completed = 0
        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .dial: matchedDIAL = true
            case .https: matchedHTTPS = true
            case .mismatch: throw LinkError.dialMismatch
            case .deadline: return matchedDIAL ? .fallback : .refreshLocation
            case .unavailable: break
            }
            completed += 1
            if completed == 2 {
                guard matchedDIAL else { return .refreshLocation }
                return matchedHTTPS ? .verified : .fallback
            }
        }
        throw CancellationError()
    }

    static func digest(_ udn: String) -> Data? {
        guard udn.lowercased().hasPrefix("uuid:"),
              let uuid = UUID(uuidString: String(udn.dropFirst(5))) else { return nil }
        return Data(SHA256.hash(data: Data(uuid.uuidString.utf8)))
    }

    static func location(_ value: String, host: String) -> URL? {
        guard privateIPv4(host), let parts = URLComponents(string: value),
              parts.scheme == "http", parts.host == host,
              let port = parts.port, (1024...65535).contains(port),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.range(of: #"^/[A-Za-z0-9_-]{1,196}\.xml$"#, options: .regularExpression) != nil,
              !parts.path.contains(".."), !parts.path.contains("//"),
              value == "http://\(host):\(port)\(parts.path)" else { return nil }
        return parts.url
    }

    static func parse(_ payload: String, host: String) -> DIALBinding? {
        let lines = payload.components(separatedBy: "\r\n")
        guard lines.first == "NOTIFY * HTTP/1.1" else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].lowercased()
            guard headers[name] == nil else { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let service = "urn:dial-multiscreen-org:service:dial:1"
        guard headers["nt"] == service, headers["nts"] == "ssdp:alive",
              let usn = headers["usn"], usn.hasSuffix("::" + service),
              let hash = digest(String(usn.dropLast(service.count + 2))),
              let raw = headers["location"], location(raw, host: host) != nil else { return nil }
        return DIALBinding(location: raw, digest: hash)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func verify(_ host: String, _ binding: DIALBinding) async throws {
        guard let url = location(binding.location, host: host), binding.digest.count == 32 else {
            throw Failure.mismatch
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 2
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            try await readDescription(session, url, binding.digest)
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private static func readDescription(_ session: URLSession, _ url: URL, _ digest: Data) async throws {
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.expectedContentLength <= 65536 else { throw Failure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65536 else { throw Failure.unavailable }
            data.append(byte)
        }
        try validate(data, digest: digest)
    }

    static func validate(_ data: Data, digest expected: Data) throws {
        guard data.count <= 65536, let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY"), !data.contains(0) else {
            throw Failure.unavailable
        }
        let reader = Description()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.invalid, reader.devices == 1 else { throw Failure.unavailable }
        guard reader.fields["manufacturer"]?.lowercased() == "panasonic",
              reader.fields["modelName"] == "TV-55Z95A",
              let udn = reader.fields["UDN"], digest(udn) == expected else { throw Failure.mismatch }
    }

    private final class Description: NSObject, XMLParserDelegate {
        var fields: [String: String] = [:]
        var invalid = false
        var devices = 0
        private var stack: [String] = []
        private var value = ""
        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            stack.append(element)
            if stack.count > 32 { invalid = true; parser.abortParsing() }
            if stack == ["root", "device"] { devices += 1 }
            value = ""
        }
        func parser(_ parser: XMLParser, foundCharacters text: String) { value += text }
        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            if stack == ["root", "device", element], ["UDN", "manufacturer", "modelName"].contains(element) {
                if fields[element] != nil { invalid = true }
                fields[element] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            stack.removeLast()
            value = ""
        }
    }

    // Passive, source-specific SSDP. No M-SEARCH, LAN scan or service start.
    private static func notification(_ host: String) async throws -> DIALBinding {
        guard privateIPv4(host) else { throw Failure.unavailable }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var yes: Int32 = 1
        for option in [SO_REUSEADDR, SO_REUSEPORT] {
            guard setsockopt(fd, SOL_SOCKET, option, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0
                else { throw Failure.unavailable }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(1900).bigEndian
        address.sin_addr.s_addr = inet_addr("239.255.255.250")
        let bound = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var group = ip_mreq_source()
        group.imr_multiaddr = address.sin_addr
        group.imr_sourceaddr.s_addr = inet_addr(host)
        guard bound == 0, setsockopt(fd, IPPROTO_IP, IP_ADD_SOURCE_MEMBERSHIP, &group,
                                    socklen_t(MemoryLayout<ip_mreq_source>.size)) == 0 else { throw Failure.unavailable }
        var packet = [UInt8](repeating: 0, count: 8192)
        let deadline = ContinuousClock.now + .seconds(150)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            var peer = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &peer) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &packet, 8192, MSG_DONTWAIT, $0, &size)
                }
            }
            if count < 0 {
                guard errno == EAGAIN || errno == EINTR else { throw Failure.unavailable }
                try await Task.sleep(for: .milliseconds(250))
            } else if peer.sin_addr.s_addr == group.imr_sourceaddr.s_addr, count < packet.count,
                      let binding = parse(String(decoding: packet.prefix(count), as: UTF8.self), host: host) {
                return binding
            }
        }
        throw Failure.unavailable
    }
}
