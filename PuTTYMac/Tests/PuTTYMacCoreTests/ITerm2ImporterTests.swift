import XCTest
@testable import PuTTYMacCore

final class ITerm2ImporterTests: XCTestCase {
    func testParsesSSHCommandWithPortAndUser() {
        let parsed = ITerm2Importer.parseSSHCommand("ssh -p 2222 -i ~/.ssh/id_ed25519 alice@web.example.com")
        XCTAssertEqual(parsed?.host, "web.example.com")
        XCTAssertEqual(parsed?.user, "alice")
        XCTAssertEqual(parsed?.port, 2222)
    }

    func testParsesSSHCommandWithJumpHost() {
        let parsed = ITerm2Importer.parseSSHCommand("ssh -J jump.example.com -l deploy app.internal")
        XCTAssertEqual(parsed?.host, "app.internal")
        XCTAssertEqual(parsed?.user, "deploy")
        XCTAssertEqual(parsed?.port, 22)
    }

    func testIgnoresNonSSHCommand() {
        XCTAssertNil(ITerm2Importer.parseSSHCommand("/bin/zsh -l"))
        XCTAssertNil(ITerm2Importer.parseSSHCommand("ssh"))
    }

    func testImportsDynamicProfileJSON() throws {
        let json = #"""
        [
          {
            "Name": "Prod Web",
            "Command": "ssh -p 2222 alice@web.example.com",
            "Tags": ["Production"]
          }
        ]
        """#
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iterm2-test-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let sessions = try ITerm2Importer().importProfiles(from: [url])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].name, "Prod Web")
        XCTAssertEqual(sessions[0].host, "web.example.com")
        XCTAssertEqual(sessions[0].port, 2222)
        XCTAssertEqual(sessions[0].username, "alice")
        XCTAssertEqual(sessions[0].group, "Production")
        XCTAssertEqual(sessions[0].terminalType, "xterm-256color")
    }

    func testImportsPreferencesPlist() throws {
        let object: [String: Any] = [
            "New Bookmarks": [
                [
                    "Name": "Lab",
                    "Command": "ssh lab.example.com",
                    "Tags": ["Lab"]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iterm2-test-\(UUID().uuidString).plist")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let sessions = try ITerm2Importer().importProfiles(from: [url])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].name, "Lab")
        XCTAssertEqual(sessions[0].host, "lab.example.com")
        XCTAssertEqual(sessions[0].group, "Lab")
    }
}

extension ITerm2ImporterTests {
    func testImportsSSHFromInitialText() throws {
        let json = #"""
        {
          "Name": "python office VM",
          "Command": "",
          "Initial Text": "ssh deploy@192.0.2.10"
        }
        """#
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iterm2-initial-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let sessions = try ITerm2Importer().importProfiles(from: [url])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].name, "python office VM")
        XCTAssertEqual(sessions[0].host, "192.0.2.10")
        XCTAssertEqual(sessions[0].username, "deploy")
    }
}

extension ITerm2ImporterTests {
    func testParsesSSHLocalForward() {
        let parsed = ITerm2Importer.parseSSHCommand("ssh -L 9001:192.0.2.108:33062 deploy@198.51.100.20")
        XCTAssertEqual(parsed?.host, "198.51.100.20")
        XCTAssertEqual(parsed?.user, "deploy")
        XCTAssertEqual(parsed?.portForwardings, "L9001=192.0.2.108:33062")
    }
}
