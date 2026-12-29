import Foundation

/// Onde os comandos rodam: neste Mac, ou em outro por SSH (sem senha, com chave ou Tailscale SSH)
struct Host: Sendable, Equatable {
    var ssh: String?          // ex.: usuario@meu-mac-mini

    static let local = Host(ssh: nil)
    var isLocal: Bool { ssh == nil }
    var webName: String { ssh.map { String($0.split(separator: "@").last ?? "") } ?? "localhost" }

    @discardableResult
    func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
        guard let ssh else { return Shell.run(path, args) }
        let socket = NSHomeDirectory() + "/.ssh/portas-%C"
        return Shell.run("/usr/bin/ssh", [
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=6",
            "-o", "ControlMaster=auto", "-o", "ControlPath=\(socket)", "-o", "ControlPersist=60",
            ssh, ([path] + args).map(Shell.quote).joined(separator: " "),
        ])
    }

    var docker: String? {
        let paths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker"]
        if isLocal {
            return (paths + [NSHomeDirectory() + "/.orbstack/bin/docker"])
                .first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        // no outro Mac o caminho é descoberto na hora
        let found = run("/bin/sh", ["-c", "ls \(paths.joined(separator: " ")) $HOME/.orbstack/bin/docker 2>/dev/null | head -1"])
            .out.trimmingCharacters(in: .whitespacesAndNewlines)
        return found.isEmpty ? nil : found
    }
}

enum Shell {
    static func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do { try task.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
