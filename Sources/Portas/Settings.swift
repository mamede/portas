import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Form {
            Toggle("Abrir junto com o Mac", isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.launchAtLogin = $0 }))
            Toggle("Mostrar no Dock", isOn: $prefs.showInDock)
                .onChange(of: prefs.showInDock) {
                    NSApp.setActivationPolicy(prefs.showInDock ? .regular : .accessory)
                    NSApp.activate()
                }
            Picker("Na barra de menus", selection: $prefs.barLabel) {
                ForEach(BarLabel.allCases) { Text($0.rawValue).tag($0) }
            }
            Stepper("Esquecido após \(prefs.staleHours) h", value: $prefs.staleHours, in: 1...72)
            Stepper("ou acima de \(megabytes(prefs.staleMB))", value: $prefs.staleMB, in: 100...4000, step: 100)
            TextField("Outro Mac", text: $prefs.remote, prompt: Text("usuario@nome-do-mac"))
            Toggle("Avisar sobre versões novas", isOn: $prefs.checkUpdates)
            LabeledContent("Versão \(Updater.current)") {
                Button("Procurar agora") { Task { await updater.check(manual: true) } }
            }
            if let status = updater.status { Text(status).font(.caption).foregroundStyle(.secondary) }
            UpdateBanner()
            if !prefs.hidden.isEmpty {
                LabeledContent("Ocultos") {
                    VStack(alignment: .trailing) {
                        ForEach(prefs.hidden.sorted(), id: \.self) { key in
                            Button("Mostrar " + (prefs.names[key] ?? String(key.drop { $0 != ":" }.dropFirst()))) {
                                prefs.hidden.remove(key)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }
}
