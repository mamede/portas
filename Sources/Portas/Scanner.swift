import Foundation

struct PortEntry: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case server, docker, app }

    let port: Int
    let pid: Int32
    let process: String
    let command: String
    let cwd: String
    let exposed: Bool          // acessível pela rede local, não só pelo próprio Mac
    var container: String? = nil
    var stack: String? = nil   // projeto do docker compose
    var kind = Kind.app
    var seconds = 0            // há quanto tempo o processo roda
    var memory = 0             // em MB
    var branch = ""

    var id: String { "\(pid):\(port)" }
    var folder: String {
        if cwd == "/" || cwd.isEmpty || container != nil { return "" }
        return (cwd as NSString).abbreviatingWithTildeInPath
    }
    var isDockerEngine: Bool {
        let p = process.lowercased()
        return p.hasPrefix("com.docke") || p.hasPrefix("orbstack") || p.hasPrefix("vpnkit")
    }
    var uptime: String {
        if seconds >= 86_400 { return "\(seconds / 86_400) d" }
        if seconds >= 3_600 { return "\(seconds / 3_600) h" }
        return "\(seconds / 60) min"
    }

    /// O que de fato está rodando, em vez de só "node"
    var service: (name: String, icon: String) {
        if let container {
            let n = container.lowercased()
            if n.contains("kong") { return ("API (Kong)", "arrow.left.arrow.right") }
            if n.contains("studio") { return ("Studio", "slider.horizontal.3") }
            if n.contains("inbucket") || n.contains("mail") { return ("E-mail de teste", "envelope.fill") }
            if n.contains("analytics") { return ("Logs", "waveform") }
            if n.contains("_db_") || n.hasSuffix("-pg") || n.contains("postgres") || n.hasSuffix("-db") {
                return ("Postgres", "cylinder.fill")
            }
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

    var isWeb: Bool { service.icon != "cylinder.fill" }
}

enum Scanner {
    /// nil = não deu para falar com o Mac
    static func scan(_ host: Host) -> [PortEntry]? {
        // -F: saída para máquina (p=pid, c=nome, n=endereço)
        let listing = host.run("/usr/sbin/lsof", ["+c", "0", "-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"])
        if !host.isLocal && (listing.status == 255 || listing.status < 0) { return nil }

        var found: [String: (pid: Int32, name: String, port: Int, exposed: Bool)] = [:]
        var pid: Int32 = 0
        var name = ""
        for line in listing.out.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": name = value.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                guard let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]) else { continue }
                let address = String(value[..<colon])
                let exposed = !(address.hasPrefix("127.") || address == "[::1]")
                let key = "\(pid):\(port)"
                found[key] = (pid, name, port, exposed || (found[key]?.exposed ?? false))
            default: break
            }
        }
        if found.isEmpty { return [] }

        let pids = Set(found.values.map(\.pid)).map(String.init).joined(separator: ",")
        let commands = commandsByPid(pids, host)
        let folders = foldersByPid(pids, host)
        let stats = statsByPid(pids, host)
        let containers = found.values.contains { $0.name.lowercased().hasPrefix("com.docke") || $0.name.lowercased().hasPrefix("orbstack") }
            ? containersByPort(host) : [:]
        var branches: [String: String] = [:]

        return found.values.map { item in
            let command = commands[item.pid] ?? item.name
            let cwd = folders[item.pid] ?? ""
            var entry = PortEntry(port: item.port, pid: item.pid, process: item.name, command: command,
                                  cwd: cwd, exposed: item.exposed)
            // Python e afins rodam de dentro de um .app do sistema, mas são servidores de projeto
            let isRuntime = ["node", "python", "ruby", "java", "deno", "bun", "php", "next-server"]
                .contains { item.name.lowercased().hasPrefix($0) }
            let inFolder = cwd != "/" && !cwd.isEmpty
            // o Python do Xcode mora em /Applications, mas é usado para servidores de projeto
            if isRuntime && inFolder && (!command.hasPrefix("/Applications/") || command.hasPrefix("/Applications/Xcode")) {
                entry.kind = .server
            } else if entry.isDockerEngine {
                // sem container é porta interna do próprio Docker/OrbStack
                if let found = containers[item.port] {
                    entry.kind = .docker
                    entry.container = found.name
                    entry.stack = found.stack
                }
            } else if !(command.contains(".app/Contents/") || command.hasPrefix("/System/")
                        || command.hasPrefix("/usr/libexec/") || !inFolder) {
                entry.kind = .server
            }
            if entry.container == nil, let stat = stats[item.pid] {
                entry.seconds = stat.seconds
                entry.memory = stat.memory
            }
            if entry.kind == .server {
                if branches[cwd] == nil {
                    branches[cwd] = host.run("/usr/bin/git", ["-C", cwd, "branch", "--show-current"]).out
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                entry.branch = branches[cwd] ?? ""
            }
            return entry
        }
        .sorted { $0.port < $1.port }
    }

    static func commandsByPid(_ pids: String, _ host: Host) -> [Int32: String] {
        var result: [Int32: String] = [:]
        for line in host.run("/bin/ps", ["-ww", "-o", "pid=,command=", "-p", pids]).out.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int32(parts[0]) { result[pid] = String(parts[1]) }
        }
        return result
    }

    private static func statsByPid(_ pids: String, _ host: Host) -> [Int32: (seconds: Int, memory: Int)] {
        var result: [Int32: (seconds: Int, memory: Int)] = [:]
        for line in host.run("/bin/ps", ["-o", "pid=,etime=,rss=", "-p", pids]).out.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 3, let pid = Int32(parts[0]), let kb = Int(parts[2]) else { continue }
            result[pid] = (seconds(String(parts[1])), kb / 1024)
        }
        return result
    }

    // etime vem como [[dd-]hh:]mm:ss
    private static func seconds(_ etime: String) -> Int {
        let split = etime.split(separator: "-")
        let days = split.count == 2 ? Int(split[0]) ?? 0 : 0
        let clock = split.last?.split(separator: ":").compactMap { Int($0) } ?? []
        return days * 86_400 + clock.reduce(0) { $0 * 60 + $1 }
    }

    private static func foldersByPid(_ pids: String, _ host: Host) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var pid: Int32 = 0
        for line in host.run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", pids, "-F", "pn"]).out.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n" { result[pid] = String(line.dropFirst()) }
        }
        return result
    }

    private static func containersByPort(_ host: Host) -> [Int: (name: String, stack: String)] {
        guard let docker = host.docker else { return [:] }
        var result: [Int: (name: String, stack: String)] = [:]
        let out = host.run(docker, ["ps", "--format", "{{.Names}}\t{{.Ports}}\t{{.Label \"com.docker.compose.project\"}}"]).out
        for line in out.split(separator: "\n") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 3 else { continue }
            // ex.: 0.0.0.0:54322->5432/tcp, [::]:8000-8002->8000-8002/tcp
            for mapping in columns[1].components(separatedBy: ", ") {
                guard let arrow = mapping.range(of: "->"),
                      let published = mapping[..<arrow.lowerBound].split(separator: ":").last else { continue }
                let bounds = published.split(separator: "-").compactMap { Int($0) }
                guard let first = bounds.first, let last = bounds.last, first <= last else { continue }
                for port in first...last { result[port] = (String(columns[0]), String(columns[2])) }
            }
        }
        return result
    }
}
