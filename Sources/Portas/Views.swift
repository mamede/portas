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

struct ContentView: View {
    @StateObject var model = Model()
    @State private var search = ""
    @State private var showApps = false

    var body: some View {
        ScrollView {
            Board(model: model, search: $search, showApps: $showApps)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .frame(minWidth: 760, minHeight: 480)
        .task {
            while !Task.isCancelled {
                if !model.busy { await model.refresh() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog(model.request?.title ?? "", isPresented: bound($model.request),
                            presenting: model.request) { request in
            Button(request.force ? "Forçar" : "Derrubar", role: .destructive) { Task { await model.stop(request) } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text($0.message) }
        .alert("Não deu", isPresented: bound($model.message), presenting: model.message) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private func bound<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

struct Board: View {
    @ObservedObject var model: Model
    @Binding var search: String
    @Binding var showApps: Bool
    var snapshot = false

    private var filtered: [PortEntry] {
        model.entries.filter { e in
            search.isEmpty || "\(e.port) \(e.name) \(e.stack ?? "") \(e.cwd)".localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        let groups = ProjectGroup.build(filtered)
        let apps = filtered.filter { $0.kind == .app }
        VStack(alignment: .leading, spacing: 22) {
            header
            if model.loaded && groups.isEmpty {
                Text(search.isEmpty ? "Nenhum servidor de pé." : "Nada com “\(search)”.")
                    .foregroundStyle(Theme.soft).frame(maxWidth: .infinity).padding(40)
            }
            // duas colunas, sempre preenchendo a mais baixa
            HStack(alignment: .top, spacing: 16) {
                ForEach(Array(columns(groups).enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 16) {
                        ForEach(column) { Card(group: $0, model: model) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !apps.isEmpty { appsSection(apps) }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 28)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Portas").font(.system(size: 34, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    stat("servidores", model.entries.filter { $0.kind == .server }.count, .green)
                    stat("no Docker", model.entries.filter { $0.kind == .docker }.count, .blue)
                    stat("de memória", megabytes(ProjectGroup.build(model.entries).reduce(0) { $0 + $1.memory }), .purple)
                    stat("abertas na rede", model.entries.filter { $0.exposed && $0.kind != .app }.count, Theme.warn)
                }
            }
            Spacer()
            if model.busy { ProgressView().controlSize(.small) }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.soft)
                if snapshot {
                    Text("Porta ou projeto").foregroundStyle(Theme.soft).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Porta ou projeto", text: $search).textFieldStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(width: 230)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().stroke(Theme.line))
        }
    }

    private func stat(_ label: String, _ value: CustomStringConvertible, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(value.description + " " + label).font(.callout).foregroundStyle(Theme.soft)
        }
    }

    private func columns(_ groups: [ProjectGroup]) -> [[ProjectGroup]] {
        var result: [[ProjectGroup]] = [[], []]
        var height = [0, 0]
        for group in groups {
            let i = height[0] <= height[1] ? 0 : 1
            result[i].append(group)
            height[i] += group.entries.count * 2 + group.sections.count + 3
        }
        return result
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                    ForEach(apps) { e in
                        PortRow(entry: e, model: model)
                            .padding(.vertical, 2)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }
}

func megabytes(_ mb: Int) -> String {
    mb < 1024 ? "\(mb) MB" : String(format: "%.1f GB", Double(mb) / 1024).replacingOccurrences(of: ".", with: ",")
}

struct Card: View {
    let group: ProjectGroup
    @ObservedObject var model: Model

    var body: some View {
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
                            Text(group.title.prefix(1).uppercased()).font(.system(size: 20, weight: .heavy, design: .rounded))
                        }
                    }
                    .foregroundStyle(.black.opacity(0.7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
                    Text(summary).font(.caption).foregroundStyle(Theme.soft).lineLimit(1)
                }
                Spacer()
                if group.entries.count > 1 {
                    StopAll(label: "Derrubar tudo") { model.ask(group.title, group.entries) }
                }
            }
            .padding(14)

            ForEach(group.sections) { section in
                Rectangle().fill(Theme.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    if !section.title.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch").foregroundStyle(tint)
                            Text(section.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text(section.detail).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head)
                            Spacer()
                            if group.sections.count > 1 && section.entries.count > 1 {
                                StopAll(label: "Derrubar") { model.ask(section.title, section.entries) }
                            }
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.bottom, 2)
                        .frame(height: 24)
                    }
                    ForEach(section.entries) { PortRow(entry: $0, tint: tint, model: model) }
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
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(label, action: run)
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(hover ? Theme.danger : Theme.soft)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background((hover ? Theme.danger : .white).opacity(0.1), in: Capsule())
            .onHover { hover = $0 }
    }
}

struct PortRow: View {
    let entry: PortEntry
    var tint: Color = .white
    @ObservedObject var model: Model
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.service.icon)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.service.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if !entry.uptime.isEmpty {
                    Text("há \(entry.uptime) · \(megabytes(entry.memory))").font(.caption2).foregroundStyle(Theme.soft)
                }
            }
            Spacer(minLength: 4)
            if entry.exposed {
                Image(systemName: "wifi").font(.caption).foregroundStyle(Theme.warn)
                    .help("Outros aparelhos da sua rede alcançam essa porta")
            }
            Text(":" + String(entry.port))
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .frame(width: 66, alignment: .trailing)
            action("arrow.up.right", "Abrir no navegador", .white) {
                NSWorkspace.shared.open(URL(string: "http://localhost:\(entry.port)")!)
            }
            .opacity(entry.isWeb ? (hover ? 1 : 0.55) : 0)
            .disabled(!entry.isWeb)
            action("power", "Derrubar", Theme.danger) { model.ask(entry) }
                .opacity(hover ? 1 : 0.6)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(hover ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hover = $0 }
        .help(entry.command)
        .contextMenu {
            if !entry.cwd.isEmpty && entry.cwd != "/" && entry.container == nil {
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
