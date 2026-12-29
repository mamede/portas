import AppKit
import CryptoKit
import SwiftUI

/// Procura versões novas nas releases do GitHub; só instala se a pessoa pedir
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let digest: String?
        }
        let tag_name: String
        let body: String?
        let assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    @Published private(set) var available: Release?
    @Published private(set) var status: String?
    @Published private(set) var busy = false

    private var feed: URL {
        // só para testar: aceita um feed local
        if let text = ProcessInfo.processInfo.environment["PORTAS_FEED"],
           let url = URL(string: text), url.host == "127.0.0.1" { return url }
        return URL(string: "https://api.github.com/repos/mamede/portas/releases/latest")!
    }

    func start() {
        Task {
            while true {
                if Prefs.shared.checkUpdates { await check() }
                try? await Task.sleep(for: .seconds(6 * 3_600))
            }
        }
    }

    /// `manual`: responde mesmo sem novidade e mostra de novo uma versão pulada
    func check(manual: Bool = false) async {
        if manual { status = "Procurando…" }
        do {
            let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                throw Failure(code == 404 ? "Nenhuma versão publicada." : "O GitHub respondeu \(code).")
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let newer = release.version.compare(Self.current, options: .numeric) == .orderedDescending
            available = newer && (manual || release.version != Prefs.shared.skippedVersion) ? release : nil
            status = manual && !newer ? "Você já está na versão mais nova." : nil
        } catch {
            if manual { status = error.localizedDescription }
        }
    }

    func skip() {
        Prefs.shared.skippedVersion = available?.version ?? ""
        available = nil
        status = nil
    }

    func install(relaunch: Bool = true) async -> Bool {
        guard let release = available, !busy else { return false }
        busy = true
        status = "Baixando a versão \(release.version)…"
        defer { busy = false }
        do {
            let app = Bundle.main.bundleURL
            guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/") else {
                throw Failure("Mova o Portas para Aplicativos e abra de novo.")
            }
            guard let asset = release.assets.first(where: { $0.name == "Portas.zip" }), let digest = asset.digest else {
                throw Failure("A versão publicada está sem o Portas.zip.")
            }
            let (file, _) = try await URLSession.shared.download(from: asset.browser_download_url)
            let hash = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
            guard digest == "sha256:" + hash else { throw Failure("O download veio diferente do publicado.") }

            // pasta temporária no mesmo volume do app, para a troca ser segura
            let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                     appropriateFor: app, create: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try tool("/usr/bin/ditto", "-x", "-k", file.path, folder.path)
            let new = folder.appendingPathComponent("Portas.app")
            let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
            guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                  info?["CFBundleShortVersionString"] as? String == release.version else {
                throw Failure("O pacote baixado não é o Portas \(release.version).")
            }
            try tool("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
            _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
            available = nil
            status = "Atualizado para \(release.version)."
            if relaunch {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", app.path]
                try process.run()
                NSApp.terminate(nil)
            }
            return true
        } catch {
            status = "Não atualizou: \(error.localizedDescription)"
            return false
        }
    }

    private func tool(_ path: String, _ args: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure("O pacote baixado está corrompido.") }
    }
}

/// Faixa "tem versão nova", na janela e no menu
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if let release = updater.available {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Label("Versão \(release.version) disponível", systemImage: "arrow.down.circle.fill")
                        .fontWeight(.semibold)
                        .help(release.body ?? "")
                    Spacer()
                    Button("Pular esta") { updater.skip() }.buttonStyle(.plain).foregroundStyle(.secondary)
                    Button(updater.busy ? "Atualizando…" : "Atualizar") { Task { await updater.install() } }
                        .disabled(updater.busy)
                }
                if let status = updater.status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
