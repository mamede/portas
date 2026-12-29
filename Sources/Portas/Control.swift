import Foundation

/// Algo derrubado pelo app, guardado para poder religar
struct Stopped: Codable, Identifiable, Sendable {
    var id = UUID()
    let name: String
    let project: String
    let port: Int
    let remote: Bool
    let container: String?
    let cwd: String
    let command: String?      // já com aspas, pronto para o shell
    var date = Date()

    var canRestart: Bool { container != nil || command != nil }
}

enum StopResult: Sendable { case stopped, stillRunning, failed(String) }

enum Control {
    /// Container: `docker stop`. Processo: SIGTERM (ou SIGKILL se `force`).
    static func stop(_ entry: PortEntry, on host: Host, force: Bool = false) -> StopResult {
        if let container = entry.container, let docker = host.docker {
            return host.run(docker, ["stop", container]).status == 0
                ? .stopped : .failed("O Docker não conseguiu parar \(container).")
        }
        if entry.isDockerEngine {
            return .failed("Essa porta é do próprio Docker. Encerre pelo Docker Desktop.")
        }
        // O PID pode ter sido reaproveitado desde a última leitura
        let pid = String(entry.pid)
        guard let current = Scanner.commandsByPid(pid, host)[entry.pid] else { return .stopped }
        guard current == entry.command else { return .failed("O processo mudou. Atualize a lista e tente de novo.") }

        if host.run("/bin/kill", [force ? "-KILL" : "-TERM", pid]).status != 0 {
            return .failed("Sem permissão para encerrar o processo \(pid).")
        }
        for _ in 0..<20 {
            usleep(100_000)
            if Scanner.commandsByPid(pid, host)[entry.pid] == nil { return .stopped }
        }
        return .stillRunning
    }

    /// Lido ANTES de derrubar. Só neste Mac: no outro, apenas containers religam.
    static func restartCommand(_ entry: PortEntry, on host: Host) -> String? {
        guard entry.container == nil, host.isLocal, entry.kind == .server else { return nil }
        var args = arguments(entry.pid)
        // next-server e afins trocam o próprio nome: o comando de verdade está no processo pai
        if let first = args?.first, first.contains(" "), !FileManager.default.fileExists(atPath: first) {
            let parent = host.run("/bin/ps", ["-o", "ppid=", "-p", String(entry.pid)]).out
                .trimmingCharacters(in: .whitespacesAndNewlines)
            args = Int32(parent).flatMap(arguments)
        }
        // "-" é script recebido pela entrada padrão: não há como repetir
        guard let args, !args.isEmpty, !args.contains("-"), !(args[0].contains(" ") && args.count == 1) else { return nil }
        return args.map(Shell.quote).joined(separator: " ")
    }

    /// argv exato do processo, com os argumentos separados como foram passados
    private static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let count = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var index = 4
        while index < size && buffer[index] != 0 { index += 1 }   // caminho do executável
        while index < size && buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while result.count < count && index < size {
            let end = buffer[index..<size].firstIndex(of: 0) ?? size
            result.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return result
    }

    static func logFile(_ port: Int) -> String { NSHomeDirectory() + "/Library/Logs/Portas/\(port).log" }

    static func restart(_ item: Stopped, on host: Host) -> Bool {
        if let container = item.container {
            guard let docker = host.docker else { return false }
            return host.run(docker, ["start", container]).status == 0
        }
        guard let command = item.command, host.isLocal else { return false }
        let log = logFile(item.port)
        try? FileManager.default.createDirectory(atPath: (log as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        // shell de login interativo para ter o mesmo PATH do terminal (nvm, homebrew etc.)
        let script = "cd \(Shell.quote(item.cwd)) && nohup \(command) > \(Shell.quote(log)) 2>&1 < /dev/null &"
        return Shell.run("/bin/zsh", ["-lic", script]).status == 0
    }

    /// Alguém segura a porta mesmo sem aparecer na lista (processo de outro usuário)?
    static func isBusy(_ port: Int) -> Bool {
        guard port > 0, port < 65_536 else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result != 0 && errno == EADDRINUSE
    }
}
