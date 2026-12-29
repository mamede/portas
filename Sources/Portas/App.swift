import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }
        }
        let host = Host(ssh: value("--host"))

        // Uso sem janela, para testar e automatizar
        if args.contains("--list") {
            guard let entries = Scanner.scan(host) else { print("sem conexão"); exit(1) }
            for e in entries {
                print("\(e.port)\t\(e.service.name)\t\(e.pid)\t\(e.uptime)\t\(e.memory) MB\t\(e.container ?? e.folder)")
            }
            return
        }
        if let port = value("--stop").flatMap(Int.init) {
            MainActor.assumeIsolated { CLI.stop(port, host) }
        }
        if value("--restart").flatMap(Int.init) != nil {
            MainActor.assumeIsolated { CLI.restart(Int(value("--restart")!)!, host) }
        }
        if args.contains("--check") || args.contains("--update") {
            MainActor.assumeIsolated { CLI.update(install: args.contains("--update")) }
        }
        if let state = value("--login") {
            MainActor.assumeIsolated {
                Prefs.shared.launchAtLogin = state == "on"
                print("abrir no login: \(Prefs.shared.launchAtLogin)")
            }
            return
        }
        if let path = value("--snapshot") {
            MainActor.assumeIsolated { Render.snapshot(to: path, host: host, menu: args.contains("--menu")) }
            return
        }
        if let folder = value("--icon") {
            MainActor.assumeIsolated { Render.iconset(to: folder) }
            return
        }
        PortasApp.main()
    }
}

/// `--stop` e `--restart` passam pelo mesmo caminho dos botões
@MainActor
enum CLI {
    static func stop(_ port: Int, _ host: Host) -> Never {
        let model = Model(host: host)
        Task {
            await model.refresh()
            let matches = model.entries.filter { $0.port == port }
            if matches.isEmpty { print("nada na porta \(port)") } else {
                await model.stop(StopRequest(title: "", message: "", entries: matches))
                let item = model.history.first { $0.port == port }
                print(model.message ?? "derrubado; religável: \(item?.canRestart ?? false)")
            }
            UserDefaults.standard.synchronize()
            exit(0)
        }
        RunLoop.main.run()
        exit(1)
    }

    static func update(install: Bool) -> Never {
        Task {
            let updater = Updater.shared
            await updater.check(manual: true)
            if let release = updater.available {
                print("\(Updater.current) -> \(release.version) disponível")
                if install {
                    let ok = await updater.install(relaunch: false)
                    print(updater.status ?? "")
                    exit(ok ? 0 : 1)
                }
            } else {
                print("\(Updater.current): \(updater.status ?? "sem novidade")")
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(1)
    }

    static func restart(_ port: Int, _ host: Host) -> Never {
        let model = Model(host: host)
        Task {
            guard let item = model.history.first(where: { $0.port == port }) else { print("sem histórico"); exit(1) }
            await model.restart(item)
            print(model.message ?? "religado")
            UserDefaults.standard.synchronize()
            exit(0)
        }
        RunLoop.main.run()
        exit(1)
    }
}

struct PortasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var local = Model.local
    @StateObject private var prefs = Prefs.shared

    var body: some Scene {
        Window("Portas", id: "main") { ContentView(local: local) }
            .defaultSize(width: 1000, height: 760)
            .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MenuPanel(model: local, prefs: prefs)
        } label: {
            MenuLabel(model: local, prefs: prefs)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        Model.local.start(every: 3)
        Updater.shared.start()
        // aberto junto com o Mac: fica só na barra de menus
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == kAEOpenApplication,
           event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async { NSApp.windows.filter { $0.title == "Portas" }.forEach { $0.close() } }
        } else {
            NSApp.setActivationPolicy(Prefs.shared.showInDock ? .regular : .accessory)
            NSApp.activate()
        }
    }
    // fechar a janela mantém o ícone na barra de menus
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
