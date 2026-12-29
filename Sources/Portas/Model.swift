import SwiftUI

/// Um bloco dentro do cartão: uma worktree ou pasta
struct Block: Identifiable {
    let id: String
    let title: String
    let detail: String
    let entries: [PortEntry]
}

/// Um cartão: tudo que pertence ao mesmo projeto
struct ProjectGroup: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let isDocker: Bool
    let blocks: [Block]

    var entries: [PortEntry] { blocks.flatMap(\.entries) }
    var memory: Int { Self.memory(entries) }

    /// Um processo com várias portas conta a memória uma vez só
    static func memory(_ list: [PortEntry]) -> Int {
        Dictionary(list.map { ($0.pid, $0.memory) }, uniquingKeysWith: { a, _ in a }).values.reduce(0, +)
    }

    static func build(_ entries: [PortEntry]) -> [ProjectGroup] {
        Dictionary(grouping: entries.filter { $0.kind != .app }, by: key)
            .map { key, list in
                let first = list[0]
                if first.kind == .docker {
                    let block = Block(id: key, title: "", detail: "", entries: list.sorted { $0.port < $1.port })
                    return ProjectGroup(id: key, title: String(key.dropFirst(7)), subtitle: "Docker",
                                        isDocker: true, blocks: [block])
                }
                let blocks = Dictionary(grouping: list, by: \.cwd).map { cwd, items in
                    let worktree = place(cwd).worktree
                    let branch = items[0].branch
                    let title = branch.isEmpty ? (worktree.map { "worktree " + $0 } ?? items[0].folder) : branch
                    let detail = worktree.map { branch.isEmpty ? "" : "worktree " + $0 } ?? (branch.isEmpty ? "" : items[0].folder)
                    return Block(id: cwd, title: title, detail: detail, entries: items.sorted { $0.port < $1.port })
                }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                return ProjectGroup(id: key, title: place(first.cwd).project,
                                    subtitle: blocks.count > 1 ? "\(blocks.count) worktrees" : "",
                                    isDocker: false, blocks: blocks)
            }
            .sorted { ($0.isDocker ? 1 : 0, -$0.entries.count, $0.title) < ($1.isDocker ? 1 : 0, -$1.entries.count, $1.title) }
    }

    /// Projeto e, se for o caso, worktree do Codex (~/.codex/worktrees/<id>/<projeto>)
    private static func place(_ cwd: String) -> (project: String, worktree: String?) {
        let parts = cwd.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "worktrees"), parts.count > i + 2 { return (parts[i + 2], parts[i + 1]) }
        return ((cwd as NSString).lastPathComponent, nil)
    }

    static func key(_ e: PortEntry) -> String {
        if e.kind == .docker { return "docker:" + (e.stack.flatMap { $0.isEmpty ? nil : $0 } ?? e.container ?? e.process) }
        return "dir:" + place(e.cwd).project
    }
}

struct StopRequest: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let entries: [PortEntry]
    var force = false
}

@MainActor
final class Model: ObservableObject {
    /// O Mac onde o app roda; é ele que aparece na barra de menus
    static let local = Model(host: .local)

    @Published var host: Host
    @Published var entries: [PortEntry] = []
    @Published var loaded = false
    @Published var unreachable = false
    @Published var busy = false
    @Published var request: StopRequest?
    @Published var message: String?
    private var loop: Task<Void, Never>?
    private let prefs = Prefs.shared

    init(host: Host) { self.host = host }

    func start(every seconds: Int) {
        loop?.cancel()
        loop = Task {
            while !Task.isCancelled {
                if !busy { await refresh() }
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }

    func stopLoop() { loop?.cancel() }

    func refresh() async {
        let host = host
        let result = await Task.detached { Scanner.scan(host) }.value
        guard host == self.host else { return }
        unreachable = result == nil
        let fresh = result ?? []
        if fresh.map(\.id) != entries.map(\.id) {
            withAnimation(.spring(duration: 0.35)) { entries = fresh }
        } else {
            entries = fresh
        }
        loaded = true
    }

    /// Sem os projetos ocultos
    var visible: [PortEntry] { entries.filter { $0.kind == .app || !prefs.hidden.contains(ProjectGroup.key($0)) } }
    var servers: [PortEntry] { visible.filter { $0.kind != .app } }
    var stale: [PortEntry] { visible.filter(prefs.isStale) }

    func title(_ group: ProjectGroup) -> String { prefs.names[group.id] ?? group.title }

    private var place: String { host.isLocal ? "" : " no \(host.webName)" }

    func ask(_ e: PortEntry) {
        var text: String
        if e.container != nil {
            text = "O container \(e.container!) será parado\(place)."
        } else {
            let others = entries.filter { $0.pid == e.pid && $0.port != e.port }.map { String($0.port) }
            text = "O processo \(e.pid) será encerrado\(place)."
            if !others.isEmpty { text += " Ele também usa: \(others.joined(separator: ", "))." }
            if e.kind == .app { text += " É um app ou serviço do macOS; ele pode parar de funcionar ou voltar sozinho." }
        }
        request = StopRequest(title: "Derrubar \(e.service.name) (porta \(e.port))?", message: text, entries: [e])
    }

    func ask(_ title: String, _ list: [PortEntry]) {
        let ports = list.map { String($0.port) }.joined(separator: ", ")
        request = StopRequest(title: title, message: "Libera as portas \(ports)\(place).", entries: list)
    }

    func stop(_ request: StopRequest) async {
        busy = true
        self.request = nil
        let host = host
        var stubborn: [PortEntry] = []
        var done: Set<String> = []
        for entry in request.entries {
            // um processo com várias portas só precisa ser encerrado uma vez
            guard done.insert(entry.container ?? String(entry.pid)).inserted else { continue }
            let force = request.force
            let (command, result) = await Task.detached {
                (Control.restartCommand(entry, on: host), Control.stop(entry, on: host, force: force))
            }.value
            switch result {
            case .stopped: remember(entry, command: command)
            case .stillRunning: stubborn.append(entry)
            case .failed(let reason): message = reason
            }
        }
        await refresh()
        busy = false
        guard !stubborn.isEmpty else { return }
        let names = stubborn.map { "\($0.service.name) (\($0.port))" }.joined(separator: ", ")
        if request.force {
            message = "Continua rodando: \(names)."
        } else {
            self.request = StopRequest(title: "Não encerrou. Forçar?",
                                       message: "\(names) ignorou o pedido. Forçar pode perder dados não salvos.",
                                       entries: stubborn, force: true)
        }
    }

    private func remember(_ e: PortEntry, command: String?) {
        guard e.kind != .app else { return }
        let key = ProjectGroup.key(e)
        let project = prefs.names[key] ?? String(key.drop { $0 != ":" }.dropFirst())
        var history = prefs.history.filter { !($0.port == e.port && $0.remote == !host.isLocal) }
        history.insert(Stopped(name: e.service.name, project: project, port: e.port, remote: !host.isLocal,
                               container: e.container, cwd: e.cwd, command: command), at: 0)
        prefs.history = Array(history.prefix(15))
    }

    var history: [Stopped] { prefs.history.filter { $0.remote == !host.isLocal } }

    func restart(_ item: Stopped) async {
        busy = true
        let host = host
        let started = await Task.detached { Control.restart(item, on: host) }.value
        var up = false
        if started {
            for _ in 0..<20 where !up {
                try? await Task.sleep(for: .seconds(1))
                await refresh()
                up = entries.contains { $0.port == item.port }
            }
        }
        busy = false
        if up {
            prefs.history.removeAll { $0.id == item.id }
        } else {
            message = item.container != nil
                ? "O Docker não subiu \(item.container!)."
                : "A porta \(item.port) não voltou. O log está em \(Control.logFile(item.port))."
        }
    }
}
