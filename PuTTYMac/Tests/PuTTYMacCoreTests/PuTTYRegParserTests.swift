import XCTest
@testable import PuTTYMacCore

final class PuTTYRegParserTests: XCTestCase {
    private let sample = #"""
    Windows Registry Editor Version 5.00

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Prod%20Web]
    "HostName"="web.example.com"
    "PortNumber"=dword:00000016
    "UserName"="alice"
    "Protocol"="ssh"
    "ProxyMethod"=dword:00000000
    "PingIntervalSecs"=dword:00000005
    "PortForwardings"="L3306=192.0.2.108:3306"

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Proxied]
    "HostName"="192.0.2.5"
    "PortNumber"=dword:00000af3
    "Protocol"="ssh"
    "ProxyMethod"=dword:00000003
    "ProxyHost"="192.0.2.101"
    "ProxyPort"=dword:00000c38
    "ProxyTelnetCommand"="connect %host %port\\n"
    "PortForwardings"="L3307=127.0.0.1:3306"
    """#

    func testParsesSessionsAndFields() throws {
        let parser = PuTTYRegParser()
        let sessions = try parser.parse(data: Data(sample.utf8))
        XCTAssertEqual(sessions.count, 2)

        let first = try XCTUnwrap(sessions.first)
        XCTAssertEqual(first.name, "Prod Web")
        XCTAssertEqual(first.host, "web.example.com")
        XCTAssertEqual(first.port, 22)
        XCTAssertEqual(first.username, "alice")
        XCTAssertEqual(first.pingIntervalSecs, 5)
        XCTAssertEqual(first.portForwardingList.count, 1)
        XCTAssertEqual(first.portForwardingList.first?.sshFlag, "-L")
        XCTAssertEqual(first.portForwardingList.first?.sshValue, "3306:192.0.2.108:3306")

        let proxied = try XCTUnwrap(sessions.last)
        XCTAssertEqual(proxied.name, "Proxied")
        XCTAssertEqual(proxied.port, 2803)
        XCTAssertEqual(proxied.proxyMethod, 3)
        XCTAssertEqual(proxied.proxyHost, "192.0.2.101")
        XCTAssertEqual(proxied.proxyPort, 3128)
        XCTAssertEqual(proxied.proxyTelnetCommand, #"connect %host %port\n"#)
        XCTAssertEqual(proxied.portForwardingList.first?.sshValue, "3307:127.0.0.1:3306")
    }

    func testParsesUTF16LERegistryExport() throws {
        var data = Data([0xFF, 0xFE])
        data.append(sample.data(using: .utf16LittleEndian) ?? Data())
        let sessions = try PuTTYRegParser().parse(data: data)
        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions[0].name, "Prod Web")
    }

    func testPortForwardingParsing() {
        let list = PortForwarding.parseList("L3306=192.0.2.108:3306, L3307=127.0.0.1:3306")
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].sshFlag, "-L")
        XCTAssertEqual(list[0].sshValue, "3306:192.0.2.108:3306")
        XCTAssertEqual(list[1].sshValue, "3307:127.0.0.1:3306")
    }
}
