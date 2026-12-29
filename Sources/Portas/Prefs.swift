import Foundation
import ServiceManagement

enum BarLabel: String, CaseIterable, Identifiable {
    case icon = "Só o ícone", count = "Número de servidores", memory = "Memória usada"
    var id: String { rawValue }
}

@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let store = UserDefaults.standard

    @Published var barLabel: BarLabel { didSet { store.set(barLabel.rawValue, forKey: "barLabel") } }
    @Published var staleHours: Int { didSet { store.set(staleHours, forKey: "staleHours") } }
    @Published var staleMB: Int { didSet { store.set(staleMB, forKey: "staleMB") } }
    @Published var remote: String { didSet { store.set(remote, forKey: "remote") } }
    @Published var showInDock: Bool { didSet { store.set(showInDock, forKey: "showInDock") } }
    @Published var names: [String: String] { didSet { store.set(names, forKey: "names") } }
    @Published var hidden: Set<String> { didSet { store.set(Array(hidden), forKey: "hidden") } }
    @Published var checkUpdates: Bool { didSet { store.set(checkUpdates, forKey: "checkUpdates") } }
    @Published var skippedVersion: String { didSet { store.set(skippedVersion, forKey: "skippedVersion") } }
    @Published var history: [Stopped] { didSet { store.set(try? JSONEncoder().encode(history), forKey: "history") } }

    private init() {
        barLabel = BarLabel(rawValue: store.string(forKey: "barLabel") ?? "") ?? .count
        staleHours = store.object(forKey: "staleHours") as? Int ?? 8
        staleMB = store.object(forKey: "staleMB") as? Int ?? 500
        remote = store.string(forKey: "remote") ?? ""
        showInDock = store.object(forKey: "showInDock") as? Bool ?? true
        names = store.dictionary(forKey: "names") as? [String: String] ?? [:]
        hidden = Set(store.stringArray(forKey: "hidden") ?? [])
        checkUpdates = store.object(forKey: "checkUpdates") as? Bool ?? true
        skippedVersion = store.string(forKey: "skippedVersion") ?? ""
        history = store.data(forKey: "history").flatMap { try? JSONDecoder().decode([Stopped].self, from: $0) } ?? []
    }

    func isStale(_ e: PortEntry) -> Bool {
        e.kind == .server && (e.seconds >= staleHours * 3_600 || e.memory >= staleMB)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }
}
