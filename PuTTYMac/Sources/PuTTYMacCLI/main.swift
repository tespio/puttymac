import Foundation
import PuTTYMacCore

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: puttymac-cli <sessions.reg>\n".utf8))
    exit(2)
}

do {
    let sessions = try PuTTYRegParser().parse(fileURL: URL(fileURLWithPath: arguments[1]))
    if arguments.contains("--json") {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sessions)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        exit(0)
    }
    print("sessions: \(sessions.count)")
    for session in sessions {
        print("\(session.name)\t\(session.displayTarget)\t\(session.proxyDescription)")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
