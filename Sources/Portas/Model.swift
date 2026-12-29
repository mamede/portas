import SwiftUI

/// Um bloco dentro do cartão: uma worktree ou pasta
struct Section: Identifiable {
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
    let sections: [Section]

    var entries: [PortEntry] { sections.flatMap(\.entries) }
    var memory: Int {
        Dictionary(entries.map { ($0.pid, $0.memory) }, uniquingKeysWith: { a, _ in a }).values.reduce(0, +)
    }

    static func build(_ entries: [PortEntry]) -> [ProjectGroup] {
        Dictionary(grouping: entries.filter { $0.kind != .app }, by: key)
            .map { key, list in
                let first = list[0]
                if first.kind == .docker {
                    let section = Section(id: key, title: "", detail: "", entries: list.sorted { $0.port < $1.port })
                    return ProjectGroup(id: key, title: String(key.dropFirst(7)), subtitle: "Docker",
                                        isDocker: true, sections: [section])
                }
                let sections = Dictionary(grouping: list, by: \.cwd).map { cwd, items in
                    let worktree = place(cwd).worktree
                    let branch = items[0].branch
                    let title = branch.isEmpty ? (worktree.map { "worktree " + $0 } ?? items[0].folder) : branch
                    let detail = worktree.map { branch.isEmpty ? "" : "worktree " + $0 } ?? items[0].folder
                    return Section(id: cwd, title: title, detail: detail, entries: items.sorted { $0.port < $1.port })
                }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                let subtitle = sections.count > 1 ? "\(sections.count) worktrees" : ""
                return ProjectGroup(id: key, title: place(first.cwd).project, subtitle: subtitle,
                                    isDocker: false, sections: sections)
            }
            .sorted { ($0.isDocker ? 1 : 0, -$0.entries.count, $0.title) < ($1.isDocker ? 1 : 0, -$1.entries.count, $1.title) }
    }

    /// Projeto e, se for o caso, worktree do Codex (~/.codex/worktrees/<id>/<projeto>)
    private static func place(_ cwd: String) -> (project: String, worktree: String?) {
        let parts = cwd.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "worktrees"), parts.count > i + 2 { return (parts[i + 2], parts[i + 1]) }
        return ((cwd as NSString).lastPathComponent, nil)
    }

    private static func key(_ e: PortEntry) -> String {
        if e.kind == .docker { return "docker:" + (e.stack.flatMap { $0.isEmpty ? nil : $0 } ?? e.name) }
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
    @Published var entries: [PortEntry] = []
    @Published var loaded = false
    @Published var busy = false
    @Published var request: StopRequest?
    @Published var message: String?

    init(entries: [PortEntry] = []) {
        self.entries = entries
        loaded = !entries.isEmpty
    }

    func refresh() async {
        let fresh = await Task.detached { Scanner.scan() }.value
        if fresh.map(\.id) != entries.map(\.id) {
            withAnimation(.spring(duration: 0.35)) { entries = fresh }
        } else {
            entries = fresh
        }
        loaded = true
    }

    func ask(_ e: PortEntry) {
        let text: String
        if e.container != nil {
            text = "O container \(e.name) será parado."
        } else {
            let others = entries.filter { $0.pid == e.pid && $0.port != e.port }.map { String($0.port) }
            var warning = "O processo \(e.pid) será encerrado."
            if !others.isEmpty { warning += " Ele também usa: \(others.joined(separator: ", "))." }
            if e.kind == .app { warning += " É um app ou serviço do macOS; ele pode parar de funcionar ou voltar sozinho." }
            text = warning
        }
        request = StopRequest(title: "Derrubar \(e.service.name) (porta \(e.port))?", message: text, entries: [e])
    }

    func ask(_ title: String, _ list: [PortEntry]) {
        let ports = list.map { String($0.port) }.joined(separator: ", ")
        request = StopRequest(title: "Derrubar tudo de \(title)?",
                              message: "Libera as portas \(ports).", entries: list)
    }

    func stop(_ request: StopRequest) async {
        busy = true
        var stubborn: [PortEntry] = []
        var done: Set<String> = []
        for entry in request.entries {
            // um processo com várias portas só precisa ser encerrado uma vez
            guard done.insert(entry.container ?? String(entry.pid)).inserted else { continue }
            let force = request.force
            switch await Task.detached(operation: { Scanner.stop(entry, force: force) }).value {
            case .stopped: break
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
}
