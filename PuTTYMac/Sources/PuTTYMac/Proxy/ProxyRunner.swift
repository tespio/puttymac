import Darwin
import Foundation

/// Small stdio-to-TCP bridge used as the SSH `ProxyCommand`.
///
/// PuTTY's "Telnet" proxy mode is not a standard protocol: it opens a TCP
/// connection to the proxy and sends a command such as
/// `connect host port\n`, then treats the rest of the connection as a raw
/// tunnel. This helper reproduces that behavior.
enum ProxyRunner {
    static func run(arguments: [String]) -> Never {
        signal(SIGPIPE, SIG_IGN)

        var options: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--proxy" {
                index += 1
            } else if argument.hasPrefix("--"), index + 1 < arguments.count {
                options[argument] = arguments[index + 1]
                index += 2
            } else {
                index += 1
            }
        }

        guard let host = options["--host"], let portText = options["--port"], let port = UInt16(portText) else {
            fail("proxy: missing --host or --port")
        }
        guard let proxyHost = options["--proxy-host"], !proxyHost.isEmpty,
              let proxyPortText = options["--proxy-port"], let proxyPort = UInt16(proxyPortText)
        else {
            fail("proxy: missing --proxy-host or --proxy-port")
        }

        let method = options["--method"] ?? "telnet"
        let socketFD: Int32
        do {
            socketFD = try connect(host: proxyHost, port: proxyPort)
        } catch {
            fail("proxy: \(error.localizedDescription)")
        }

        do {
            switch method {
            case "telnet":
                let template = options["--command"] ?? "connect %host %port\n"
                let command = template
                    .replacingOccurrences(of: "%host", with: host)
                    .replacingOccurrences(of: "%port", with: String(port))
                    .replacingOccurrences(of: "\\n", with: "\n")
                try sendAll(socketFD, Data(command.utf8))
            case "http":
                try httpConnect(socketFD, host: host, port: port)
            case "socks5":
                try socks5Connect(socketFD, host: host, port: port)
            default:
                fail("proxy: unsupported method \(method)")
            }
        } catch {
            close(socketFD)
            fail("proxy: \(error.localizedDescription)")
        }

        bridge(socketFD)
        exit(0)
    }

    private static func connect(host: String, port: UInt16) throws -> Int32 {
        var hints = addrinfo(
            ai_flags: 0,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: 0,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var result: UnsafeMutablePointer<addrinfo>?
        let status = host.withCString { hostPointer in
            String(port).withCString { portPointer in
                getaddrinfo(hostPointer, portPointer, &hints, &result)
            }
        }
        guard status == 0, let first = result else {
            throw ProxyError.socket(String(cString: gai_strerror(status)))
        }
        defer { freeaddrinfo(first) }

        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let info = pointer {
            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                var one: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                if Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 {
                    return fd
                }
                close(fd)
            }
            pointer = info.pointee.ai_next
        }
        throw ProxyError.socket("could not connect to \(host):\(port)")
    }

    private static func bridge(_ socketFD: Int32) {
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let count = buffer.withUnsafeMutableBytes { rawBuffer in
                    read(STDIN_FILENO, rawBuffer.baseAddress, rawBuffer.count)
                }
                if count > 0 {
                    do {
                        try sendAll(socketFD, Data(buffer[0..<count]))
                    } catch {
                        break
                    }
                } else if count == 0 {
                    break
                } else if errno != EINTR {
                    break
                }
            }
            shutdown(socketFD, SHUT_WR)
        }

        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = buffer.withUnsafeMutableBytes { rawBuffer in
                read(socketFD, rawBuffer.baseAddress, rawBuffer.count)
            }
            if count > 0 {
                var written = 0
                while written < count {
                    let result = write(STDOUT_FILENO, buffer.withUnsafeBytes { rawBuffer in
                        rawBuffer.baseAddress!.advanced(by: written)
                    }, count - written)
                    if result > 0 {
                        written += result
                    } else if result < 0 && errno == EINTR {
                        continue
                    } else {
                        return
                    }
                }
            } else if count == 0 {
                return
            } else if errno != EINTR {
                return
            }
        }
    }

    private static func sendAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < data.count {
                let result = write(fd, base.advanced(by: written), data.count - written)
                if result > 0 {
                    written += result
                } else if result < 0 && errno == EINTR {
                    continue
                } else {
                    throw ProxyError.socket("write failed")
                }
            }
        }
    }

    private static func readExact(_ fd: Int32, count: Int) throws -> [UInt8] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(count)
        var buffer = [UInt8](repeating: 0, count: count)
        while bytes.count < count {
            let result = buffer.withUnsafeMutableBytes { rawBuffer in
                read(fd, rawBuffer.baseAddress?.advanced(by: bytes.count), count - bytes.count)
            }
            if result > 0 {
                bytes.append(contentsOf: buffer[0..<result])
            } else if result < 0 && errno == EINTR {
                continue
            } else {
                throw ProxyError.socket("unexpected end of proxy handshake")
            }
        }
        return bytes
    }

    private static func httpConnect(_ fd: Int32, host: String, port: UInt16) throws {
        let request = "CONNECT \(host):\(port) HTTP/1.1\r\nHost: \(host):\(port)\r\n\r\n"
        try sendAll(fd, Data(request.utf8))

        var response = Data()
        var byte: UInt8 = 0
        while response.count < 16_384 {
            let count = read(fd, &byte, 1)
            if count == 1 {
                response.append(byte)
                if response.count >= 4, response.suffix(4) == Data([0x0D, 0x0A, 0x0D, 0x0A]) {
                    break
                }
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                throw ProxyError.socket("HTTP proxy closed during CONNECT")
            }
        }
        guard let text = String(data: response, encoding: .isoLatin1),
              let statusLine = text.components(separatedBy: "\r\n").first,
              statusLine.contains(" 200 ")
        else {
            throw ProxyError.socket("HTTP proxy rejected CONNECT")
        }
    }

    private static func socks5Connect(_ fd: Int32, host: String, port: UInt16) throws {
        try sendAll(fd, Data([0x05, 0x01, 0x00]))
        let greeting = try readExact(fd, count: 2)
        guard greeting == [0x05, 0x00] else {
            throw ProxyError.socket("SOCKS5 proxy rejected authentication")
        }

        let hostBytes = Array(host.utf8)
        guard hostBytes.count <= 255 else {
            throw ProxyError.socket("SOCKS5 hostname too long")
        }
        var request = Data([0x05, 0x01, 0x00, 0x03, UInt8(hostBytes.count)])
        request.append(contentsOf: hostBytes)
        request.append(UInt8(port >> 8))
        request.append(UInt8(port & 0xFF))
        try sendAll(fd, request)

        let header = try readExact(fd, count: 4)
        guard header[0] == 0x05, header[1] == 0x00 else {
            throw ProxyError.socket("SOCKS5 proxy rejected connection")
        }
        switch header[3] {
        case 0x01:
            _ = try readExact(fd, count: 4)
        case 0x04:
            _ = try readExact(fd, count: 16)
        case 0x03:
            let length = try readExact(fd, count: 1)[0]
            _ = try readExact(fd, count: Int(length))
        default:
            throw ProxyError.socket("SOCKS5 proxy returned an unknown address type")
        }
        _ = try readExact(fd, count: 2)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

private enum ProxyError: LocalizedError {
    case socket(String)

    var errorDescription: String? {
        switch self {
        case .socket(let message):
            return message
        }
    }
}
