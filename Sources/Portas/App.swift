import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        // `Portas --list` imprime a lista sem abrir a janela
        if CommandLine.arguments.contains("--list") {
            for e in Scanner.scan() {
                print("\(e.port)\t\(e.kind.rawValue)\t\(e.name)\t\(e.pid)\t\(e.scope)\t\(e.folder)")
            }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--stop"),
           let port = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init) {
            for e in Scanner.scan() where e.port == port { print(Scanner.stop(e)) }
            return
        }
        // `Portas --snapshot arquivo.png` e `--icon pasta.iconset` desenham sem abrir a janela
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            MainActor.assumeIsolated { Render.snapshot(to: CommandLine.arguments[i + 1]) }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > i + 1 {
            MainActor.assumeIsolated { Render.iconset(to: CommandLine.arguments[i + 1]) }
            return
        }
        PortasApp.main()
    }
}

struct PortasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Portas", id: "main") { ContentView() }
            .defaultSize(width: 980, height: 720)
            .windowStyle(.hiddenTitleBar)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
