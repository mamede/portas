import AppKit
import SwiftUI

enum Theme {
    static let background = Color(red: 0.063, green: 0.067, blue: 0.086)
    static let card = Color.white.opacity(0.045)
    static let line = Color.white.opacity(0.08)
    static let soft = Color.white.opacity(0.5)
    static let warn = Color(red: 1.0, green: 0.70, blue: 0.35)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.45)

    private static let hues: [Double] = [0.58, 0.74, 0.90, 0.07, 0.13, 0.40, 0.50, 0.66]

    /// Cor estável por projeto
    static func tint(_ text: String) -> Color {
        let sum = text.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        return Color(hue: hues[sum % hues.count], saturation: 0.55, brightness: 0.95)
    }
}

func megabytes(_ mb: Int) -> String {
    mb < 1024 ? "\(mb) MB" : String(format: "%.1f GB", Double(mb) / 1024).replacingOccurrences(of: ".", with: ",")
}

func presented<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}

struct ContentView: View {
    @ObservedObject var local: Model
    @StateObject private var remote = Model(host: Host(ssh: nil))
    @ObservedObject private var prefs = Prefs.shared
    @State private var onRemote = false
    @State private var search = ""
    @State private var showApps = false

    private var model: Model { onRemote ? remote : local }

    var body: some View {
        ScrollView {
            BoardHost(model: model, prefs: prefs, search: $search, showApps: $showApps, onRemote: $onRemote)
        }
        .id(onRemote)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .frame(minWidth: 780, minHeight: 480)
        .onChange(of: onRemote) { connect() }
        .onChange(of: prefs.remote) { connect() }
        .onDisappear { remote.stopLoop() }
    }

    private func connect() {
        guard onRemote, !prefs.remote.isEmpty else { remote.stopLoop(); return }
        let host = Host(ssh: prefs.remote)
        if remote.host != host {
            remote.host = host
            remote.entries = []
            remote.loaded = false
        }
        remote.start(every: 8)
    }
}

/// Observa o modelo da aba atual e cuida dos diálogos
struct BoardHost: View {
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs
    @Binding var search: String
    @Binding var showApps: Bool
    @Binding var onRemote: Bool
    @State private var renaming: ProjectGroup?
    @State private var newName = ""

    var body: some View {
        Board(model: model, prefs: prefs, search: $search, showApps: $showApps, onRemote: $onRemote) { group in
            newName = model.title(group)
            renaming = group
        }
        .confirmationDialog(model.request?.title ?? "", isPresented: presented($model.request),
                            presenting: model.request) { request in
            Button(request.force ? "Forçar" : "Derrubar", role: .destructive) { Task { await model.stop(request) } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text($0.message) }
        .alert("Não deu", isPresented: presented($model.message), presenting: model.message) { _ in
            Button("OK") {}
        } message: { Text($0) }
        .alert("Apelido do projeto", isPresented: presented($renaming), presenting: renaming) { group in
            TextField(group.title, text: $newName)
            Button("Salvar") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                prefs.names[group.id] = name.isEmpty || name == group.title ? nil : name
            }
            Button("Cancelar", role: .cancel) {}
        }
    }
}

struct Board: View {
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs
    @Binding var search: String
    @Binding var showApps: Bool
    @Binding var onRemote: Bool
    var snapshot = false
    var rename: (ProjectGroup) -> Void = { _ in }
    @State private var settings = false

    private var filtered: [PortEntry] {
        model.visible.filter { e in
            let name = prefs.names[ProjectGroup.key(e)] ?? ""
            return search.isEmpty || "\(e.port) \(e.service.name) \(e.stack ?? "") \(e.cwd) \(e.branch) \(name)"
                .localizedCaseInsensitiveContains(search)
        }
    }

    private var needsSetup: Bool { onRemote && prefs.remote.isEmpty }

    var body: some View {
        let groups = ProjectGroup.build(filtered)
        let apps = filtered.filter { $0.kind == .app }
        VStack(alignment: .leading, spacing: 20) {
            header
            UpdateBanner()
            if needsSetup {
                empty("Informe o outro Mac nos ajustes (usuario@nome-do-mac). Precisa de SSH sem senha.")
            } else if model.unreachable {
                empty("Não consegui falar com \(model.host.webName).")
            } else if !model.loaded {
                empty("Lendo as portas…")
            } else {
                portAnswer
                if groups.isEmpty && search.isEmpty { empty("Nenhum servidor de pé.") }
            }
            if !model.stale.isEmpty && search.isEmpty { staleBanner }
            // duas colunas, sempre preenchendo a mais baixa
            HStack(alignment: .top, spacing: 16) {
                ForEach(Array(columns(groups).enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 16) {
                        ForEach(column) { Card(group: $0, model: model, prefs: prefs, rename: rename) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !model.history.isEmpty && !needsSetup { historySection }
            if !apps.isEmpty { appsSection(apps) }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 28)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.soft).frame(maxWidth: .infinity).padding(30)
    }

    /// Buscar um número responde se a porta está livre
    @ViewBuilder private var portAnswer: some View {
        if let port = Int(search), port > 0, port < 65_536, !model.entries.contains(where: { $0.port == port }) {
            let busy = model.host.isLocal && Control.isBusy(port)
            Label(busy ? "A porta \(String(port)) está ocupada por um processo do sistema ou de outro usuário."
                       : "A porta \(String(port)) está livre.",
                  systemImage: busy ? "lock.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(busy ? Theme.warn : .green)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((busy ? Theme.warn : .green).opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var staleBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "moon.zzz.fill").foregroundStyle(Theme.warn)
            Text(model.stale.count == 1 ? "1 esquecido" : "\(model.stale.count) esquecidos").fontWeight(.semibold)
            Text("rodando há mais de \(prefs.staleHours) h ou usando mais de \(megabytes(prefs.staleMB)) · "
                 + megabytes(ProjectGroup.memory(model.stale)))
                .font(.callout).foregroundStyle(Theme.soft).lineLimit(1)
            Spacer()
            StopAll(label: "Limpar esquecidos") {
                model.ask("Limpar \(model.stale.count) esquecidos?", model.stale)
            }
        }
        .padding(14)
        .background(Theme.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Portas").font(.system(size: 34, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    stat(model.servers.filter { $0.kind == .server }.count == 1 ? "servidor" : "servidores",
                         String(model.servers.filter { $0.kind == .server }.count), .green)
                    stat("no Docker", String(model.servers.filter { $0.kind == .docker }.count), .blue)
                    stat("de memória", megabytes(ProjectGroup.memory(model.servers)), .purple)
                    stat("abertas na rede", String(model.servers.filter(\.exposed).count), Theme.warn)
                }
            }
            Spacer(minLength: 8)
            if model.busy { ProgressView().controlSize(.small) }
            HStack(spacing: 2) {
                tab("Este Mac", false)
                tab("Outro Mac", true)
            }
            .padding(3)
            .background(Theme.card, in: Capsule())
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.soft)
                if snapshot {
                    Text(search.isEmpty ? "Porta ou projeto" : search).foregroundStyle(Theme.soft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Porta ou projeto", text: $search).textFieldStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(width: 180)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().stroke(Theme.line))
            Button { settings = true } label: {
                Image(systemName: "gearshape.fill").foregroundStyle(Theme.soft)
                    .frame(width: 32, height: 32).background(Theme.card, in: Circle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $settings, arrowEdge: .bottom) { SettingsView(prefs: prefs) }
        }
    }

    private func tab(_ label: String, _ remote: Bool) -> some View {
        Button(label) { onRemote = remote }
            .buttonStyle(.plain)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(onRemote == remote ? Color.white.opacity(0.14) : .clear, in: Capsule())
            .fixedSize()
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(value + " " + label).font(.callout).foregroundStyle(Theme.soft).lineLimit(1)
        }
    }

    private func columns(_ groups: [ProjectGroup]) -> [[ProjectGroup]] {
        var result: [[ProjectGroup]] = [[], []]
        var height = [0, 0]
        for group in groups {
            let i = height[0] <= height[1] ? 0 : 1
            result[i].append(group)
            height[i] += group.entries.count * 2 + group.blocks.count + 3
        }
        return result
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Derrubados há pouco").fontWeight(.semibold)
                Spacer()
                StopAll(label: "Limpar lista", hoverColor: .white) {
                    prefs.history.removeAll { $0.remote == !model.host.isLocal }
                }
            }
            ForEach(model.history.prefix(8)) { HistoryRow(item: $0, model: model) }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func appsSection(_ apps: [PortEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(duration: 0.3)) { showApps.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(showApps ? 90 : 0))
                    Text("Apps e sistema").fontWeight(.semibold)
                    Text("\(apps.count)").foregroundStyle(Theme.soft)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showApps {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                    ForEach(apps) { e in
                        PortRow(entry: e, model: model, prefs: prefs)
                            .padding(.vertical, 2)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }
}

struct Card: View {
    let group: ProjectGroup
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs
    var rename: (ProjectGroup) -> Void

    var body: some View {
        let title = model.title(group)
        let tint = Theme.tint(group.title)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                    .overlay {
                        if group.isDocker {
                            Image(systemName: "shippingbox.fill").font(.system(size: 17, weight: .bold))
                        } else {
                            Text(title.prefix(1).uppercased()).font(.system(size: 20, weight: .heavy, design: .rounded))
                        }
                    }
                    .foregroundStyle(.black.opacity(0.7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
                    Text(summary).font(.caption).foregroundStyle(Theme.soft).lineLimit(1)
                }
                Spacer()
                if group.entries.count > 1 {
                    StopAll(label: "Derrubar tudo") { model.ask("Derrubar tudo de \(title)?", group.entries) }
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Dar um apelido…") { rename(group) }
                Button("Ocultar este projeto") { prefs.hidden.insert(group.id) }
            }

            ForEach(group.blocks) { block in
                Rectangle().fill(Theme.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    if !block.title.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: block.entries[0].branch.isEmpty ? "folder" : "arrow.triangle.branch").foregroundStyle(tint)
                            Text(block.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text(block.detail).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head)
                            Spacer()
                            if group.blocks.count > 1 && block.entries.count > 1 {
                                StopAll(label: "Derrubar") { model.ask("Derrubar \(block.title)?", block.entries) }
                            }
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.bottom, 2)
                        .frame(height: 24)
                    }
                    ForEach(block.entries) { PortRow(entry: $0, tint: tint, model: model, prefs: prefs) }
                }
                .padding(8)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line))
    }

    private var summary: String {
        var parts = [group.entries.count == 1 ? "1 porta" : "\(group.entries.count) portas"]
        if !group.subtitle.isEmpty { parts.append(group.subtitle) }
        if group.memory > 0 { parts.append(megabytes(group.memory)) }
        return parts.joined(separator: " · ")
    }
}

struct StopAll: View {
    let label: String
    var hoverColor = Theme.danger
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(label, action: run)
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(hover ? hoverColor : Theme.soft)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background((hover ? hoverColor : .white).opacity(0.1), in: Capsule())
            .onHover { hover = $0 }
    }
}

struct PortRow: View {
    let entry: PortEntry
    var tint: Color = .white
    @ObservedObject var model: Model
    @ObservedObject var prefs: Prefs
    @State private var hover = false

    var body: some View {
        // no outro Mac, só dá para abrir o que aceita conexão de fora
        let openable = entry.isWeb && (model.host.isLocal || entry.exposed)
        HStack(spacing: 10) {
            Image(systemName: entry.service.icon)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.service.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if entry.seconds > 0 {
                    Text("há \(entry.uptime) · \(megabytes(entry.memory))").font(.caption2).foregroundStyle(Theme.soft)
                }
            }
            Spacer(minLength: 4)
            if prefs.isStale(entry) {
                Image(systemName: "moon.zzz.fill").font(.caption).foregroundStyle(Theme.warn).help("Esquecido")
            }
            if entry.exposed {
                Image(systemName: "wifi").font(.caption).foregroundStyle(Theme.warn)
                    .help("Outros aparelhos da sua rede alcançam essa porta")
            }
            Text(":" + String(entry.port))
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .frame(width: 66, alignment: .trailing)
            action("arrow.up.right", "Abrir no navegador", .white) {
                NSWorkspace.shared.open(URL(string: "http://\(model.host.webName):\(entry.port)")!)
            }
            .opacity(openable ? (hover ? 1 : 0.55) : 0)
            .disabled(!openable)
            action("power", "Derrubar", Theme.danger) { model.ask(entry) }
                .opacity(hover ? 1 : 0.6)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(hover ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hover = $0 }
        .help(entry.command)
        .contextMenu {
            if model.host.isLocal && !entry.folder.isEmpty {
                Button("Mostrar pasta no Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: entry.cwd)) }
            }
            Button("Copiar comando") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.command, forType: .string)
            }
            Button("Derrubar…", role: .destructive) { model.ask(entry) }
        }
    }

    private func action(_ icon: String, _ help: String, _ color: Color, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(color.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
