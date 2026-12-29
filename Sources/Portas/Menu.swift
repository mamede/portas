import AppKit
import SwiftUI

struct MenuLabel: View {
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: model.stale.isEmpty ? "powerplug.fill" : "powerplug.portrait.fill")
            switch prefs.barLabel {
            case .icon: EmptyView()
            case .count: Text(String(model.servers.count))
            case .memory: Text(megabytes(ProjectGroup.memory(model.servers)))
            }
        }
    }
}

struct MenuPanel: View {
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs
    var snapshot = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Portas").font(.system(size: 16, weight: .bold, design: .rounded))
                Text("\(model.servers.count) de pé").font(.caption).foregroundStyle(Theme.soft)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
            }
            UpdateBanner()
            if let request = model.request { confirm(request) }
            if let message = model.message {
                HStack(alignment: .top) {
                    Text(message).font(.caption).foregroundStyle(Theme.warn)
                    Spacer()
                    Button("OK") { model.message = nil }.controlSize(.small)
                }
            }
            if snapshot { list } else {
                ScrollView { list }.frame(maxHeight: 420).fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                StopAll(label: "Abrir janela", hoverColor: .white) {
                    NSApp.setActivationPolicy(prefs.showInDock ? .regular : .accessory)
                    openWindow(id: "main")
                    NSApp.activate()
                }
                if !model.stale.isEmpty {
                    StopAll(label: "Limpar esquecidos (\(model.stale.count))", hoverColor: Theme.warn) {
                        model.ask("Limpar \(model.stale.count) esquecidos?", model.stale)
                    }
                }
                Spacer()
                StopAll(label: "Sair") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 330)
        .background(Theme.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ProjectGroup.build(model.visible)) { group in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.tint(group.title)).frame(width: 8, height: 8)
                        Text(model.title(group)).font(.system(size: 12, weight: .bold))
                        Spacer()
                        if group.entries.count > 1 {
                            StopAll(label: "Derrubar tudo") { model.ask("Derrubar tudo de \(model.title(group))?", group.entries) }
                        }
                    }
                    .padding(.bottom, 2)
                    ForEach(group.entries) { e in
                        HStack(spacing: 8) {
                            Text(":" + String(e.port)).font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.tint(group.title)).frame(width: 56, alignment: .leading)
                            Text(e.service.name).font(.system(size: 12)).lineLimit(1)
                            if !e.branch.isEmpty {
                                Text(e.branch).font(.caption2).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 2)
                            if prefs.isStale(e) { Image(systemName: "moon.zzz.fill").font(.caption2).foregroundStyle(Theme.warn) }
                            Button { model.ask(e) } label: {
                                Image(systemName: "power").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.danger)
                                    .frame(width: 20, height: 20).background(Theme.danger.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(height: 24)
                        .padding(.leading, 14)
                    }
                }
            }
            if !model.history.isEmpty {
                Text("Derrubados há pouco").font(.caption.weight(.semibold)).foregroundStyle(Theme.soft)
                ForEach(model.history.prefix(4)) { HistoryRow(item: $0, model: model) }
            }
        }
    }

    // o painel da barra não segura um diálogo, então a confirmação fica dentro dele
    private func confirm(_ request: StopRequest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(request.title).font(.system(size: 12, weight: .bold))
            Text(request.message).font(.caption).foregroundStyle(Theme.soft)
            HStack {
                Button(request.force ? "Forçar" : "Derrubar") { Task { await model.stop(request) } }
                    .buttonStyle(.borderedProminent).tint(Theme.danger)
                Button("Cancelar") { model.request = nil }
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct HistoryRow: View {
    let item: Stopped
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 8) {
            Text(":" + String(item.port)).font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.soft).frame(width: 56, alignment: .leading)
            Text("\(item.name) · \(item.project)").font(.system(size: 12)).foregroundStyle(Theme.soft).lineLimit(1)
            Spacer(minLength: 2)
            if item.canRestart {
                StopAll(label: "Religar", hoverColor: .green) { Task { await model.restart(item) } }
                    .disabled(model.busy)
            }
        }
        .frame(height: 24)
    }
}
