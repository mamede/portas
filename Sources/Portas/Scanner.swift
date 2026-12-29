import Foundation

struct PortEntry: Identifiable, Hashable {
    enum Kind: String { case server = "Servidor", docker = "Docker", app = "App" }

    let port: Int
    let pid: Int32
    let process: String
    let command: String
    let cwd: String
    let exposed: Bool          // acessível pela rede local, não só por este Mac
    let container: String?     // container Docker que publica a porta
    let kind: Kind
    var stack: String? = nil   // projeto do docker compose
    var uptime = ""            // há quanto tempo o processo roda
    var memory = 0             // em MB
    var branch = ""            // branch do git na pasta do processo

    /// O que de fato está rodando, em vez de só "node"
    var service: (name: String, icon: String) {
        if let container {
            let n = container.lowercased()
            if n.contains("kong") { return ("API (Kong)", "arrow.left.arrow.right") }
            if n.contains("studio") { return ("Studio", "slider.horizontal.3") }
            if n.contains("inbucket") || n.contains("mail") { return ("E-mail de teste", "envelope.fill") }
            if n.contains("analytics") { return ("Logs", "waveform") }
            if n.contains("_db_") || n.hasSuffix("-pg") || n.contains("postgres") { return ("Postgres", "cylinder.fill") }
            if n.contains("redis") { return ("Redis", "cylinder.fill") }
            return (container, "shippingbox.fill")
        }
        let c = command.lowercased()
        let known: [(String, String, String)] = [
            ("next-server", "Next.js", "triangle.fill"), ("next dev", "Next.js", "triangle.fill"),
            ("storybook", "Storybook", "book.fill"), ("expo", "Expo (Metro)", "iphone"),
            ("wrangler", "Wrangler", "cloud.fill"), ("vite", "Vite", "bolt.fill"),
            ("astro", "Astro", "sparkles"), ("nuxt", "Nuxt", "mountain.2.fill"),
            ("http.server", "Arquivos (http.server)", "folder.fill"), ("uvicorn", "Uvicorn", "curlybraces"),
            ("runserver", "Django", "curlybraces"), ("flask", "Flask", "curlybraces"),
        ]
        if kind == .server, let hit = known.first(where: { c.contains($0.0) }) { return (hit.1, hit.2) }
        let p = process.lowercased()
        if p.hasPrefix("python") { return ("Python", "curlybraces") }
        if p.hasPrefix("node") { return ("Node", "hexagon.fill") }
        return (process, "app.dashed")
    }

    var isWeb: Bool { !["cylinder.fill"].contains(service.icon) }

    var id: String { "\(pid):\(port)" }
    var name: String { container ?? process }
    var folder: String {
        if cwd == "/" || cwd.isEmpty || container != nil { return "" }
        return (cwd as NSString).abbreviatingWithTildeInPath
    }
    var scope: String { exposed ? "Rede local" : "Só este Mac" }
    var isDockerEngine: Bool {
        let p = process.lowercased()
        return p.hasPrefix("com.docke") || p.hasPrefix("orbstack") || p.hasPrefix("vpnkit")
    }
}

enum Shell {
    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static var docker: String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", NSHomeDirectory() + "/.orbstack/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

enum Scanner {
    static func scan() -> [PortEntry] {
        // -F: saída para máquina (p=pid, c=nome, n=endereço)
        let raw = Shell.run("/usr/sbin/lsof", ["+c", "0", "-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]).out
        var found: [String: (pid: Int32, name: String, port: Int, exposed: Bool)] = [:]
        var pid: Int32 = 0
        var name = ""
        for line in raw.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": name = value.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                guard let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]) else { continue }
                let host = String(value[..<colon])
                let exposed = !(host.hasPrefix("127.") || host == "[::1]")
                let key = "\(pid):\(port)"
                found[key] = (pid, name, port, exposed || (found[key]?.exposed ?? false))
            default: break
            }
        }
        if found.isEmpty { return [] }

        let pids = Set(found.values.map(\.pid)).map(String.init).joined(separator: ",")
        let commands = commandsByPid(pids)
        let folders = foldersByPid(pids)
        let containers = containersByPort()
        let stats = statsByPid(pids)
        var branches: [String: String] = [:]

        return found.values.map { item in
            let command = commands[item.pid] ?? item.name
            let cwd = folders[item.pid] ?? ""
            var entry = PortEntry(port: item.port, pid: item.pid, process: item.name, command: command,
                                  cwd: cwd, exposed: item.exposed, container: nil, kind: .app)
            let container = entry.isDockerEngine ? containers[item.port] : nil
            // Python e afins rodam de dentro de um .app do sistema, mas são servidores de projeto
            let isRuntime = ["node", "python", "ruby", "java", "deno", "bun", "php"]
                .contains { item.name.lowercased().hasPrefix($0) }
            let kind: PortEntry.Kind
            if isRuntime && cwd != "/" && !cwd.isEmpty && !command.hasPrefix("/Applications/") {
                kind = .server
            } else if entry.isDockerEngine {
                kind = .docker
            } else if command.contains(".app/Contents/") || command.hasPrefix("/System/")
                        || command.hasPrefix("/usr/libexec/") || cwd == "/" || cwd.isEmpty {
                kind = .app
            } else {
                kind = .server
            }
            entry = PortEntry(port: item.port, pid: item.pid, process: item.name, command: command,
                              cwd: cwd, exposed: item.exposed, container: container?.name, kind: kind,
                              stack: container?.stack)
            if container == nil, let stat = stats[item.pid] {
                entry.uptime = stat.uptime
                entry.memory = stat.memory
            }
            if kind == .server {
                if branches[cwd] == nil {
                    branches[cwd] = Shell.run("/usr/bin/git", ["-C", cwd, "branch", "--show-current"]).out
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                entry.branch = branches[cwd] ?? ""
            }
            return entry
        }
        .sorted { $0.port < $1.port }
    }

    static func commandsByPid(_ pids: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        for line in Shell.run("/bin/ps", ["-ww", "-o", "pid=,command=", "-p", pids]).out.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int32(parts[0]) { result[pid] = String(parts[1]) }
        }
        return result
    }

    private static func statsByPid(_ pids: String) -> [Int32: (uptime: String, memory: Int)] {
        var result: [Int32: (uptime: String, memory: Int)] = [:]
        for line in Shell.run("/bin/ps", ["-o", "pid=,etime=,rss=", "-p", pids]).out.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 3, let pid = Int32(parts[0]), let kb = Int(parts[2]) else { continue }
            result[pid] = (humanTime(String(parts[1])), kb / 1024)
        }
        return result
    }

    // etime vem como [[dd-]hh:]mm:ss
    private static func humanTime(_ etime: String) -> String {
        let days = etime.contains("-") ? Int(etime.prefix { $0 != "-" }) ?? 0 : 0
        if days > 0 { return "\(days) d" }
        let clock = etime.split(separator: ":").compactMap { Int($0) }
        if clock.count == 3 { return "\(clock[0]) h" }
        return "\(clock.first ?? 0) min"
    }

    private static func foldersByPid(_ pids: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var pid: Int32 = 0
        for line in Shell.run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", pids, "-F", "pn"]).out.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n" { result[pid] = String(line.dropFirst()) }
        }
        return result
    }

    private static func containersByPort() -> [Int: (name: String, stack: String)] {
        guard let docker = Shell.docker else { return [:] }
        var result: [Int: (name: String, stack: String)] = [:]
        let out = Shell.run(docker, ["ps", "--format", "{{.Names}}\t{{.Ports}}\t{{.Label \"com.docker.compose.project\"}}"]).out
        for line in out.split(separator: "\n") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 3 else { continue }
            // ex.: 0.0.0.0:54322->5432/tcp, [::]:8000-8002->8000-8002/tcp
            for mapping in columns[1].components(separatedBy: ", ") {
                guard let arrow = mapping.range(of: "->"),
                      let host = mapping[..<arrow.lowerBound].split(separator: ":").last else { continue }
                let bounds = host.split(separator: "-").compactMap { Int($0) }
                guard let first = bounds.first, let last = bounds.last, first <= last else { continue }
                for port in first...last { result[port] = (String(columns[0]), String(columns[2])) }
            }
        }
        return result
    }

    enum StopResult { case stopped, stillRunning, failed(String) }

    /// Derruba o que está na porta. Container: `docker stop`. Processo: SIGTERM (ou SIGKILL se `force`).
    static func stop(_ entry: PortEntry, force: Bool = false) -> StopResult {
        if let container = entry.container, let docker = Shell.docker {
            return Shell.run(docker, ["stop", container]).status == 0
                ? .stopped : .failed("O Docker não conseguiu parar \(container).")
        }
        if entry.isDockerEngine {
            return .failed("Essa porta é do próprio Docker. Encerre pelo Docker Desktop.")
        }
        // O PID pode ter sido reaproveitado desde a última leitura
        guard let current = commandsByPid(String(entry.pid))[entry.pid] else { return .stopped }
        guard current == entry.command else { return .failed("O processo mudou. Atualize a lista e tente de novo.") }

        if kill(entry.pid, force ? SIGKILL : SIGTERM) != 0 {
            return .failed(String(cString: strerror(errno)))
        }
        for _ in 0..<20 {
            usleep(100_000)
            if commandsByPid(String(entry.pid))[entry.pid] == nil { return .stopped }
        }
        return .stillRunning
    }
}
