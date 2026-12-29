import AppKit
import SwiftUI

@MainActor
enum Render {
    static func png(_ view: some View, scale: CGFloat, to path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    static func snapshot(to path: String) {
        let model = Model(entries: Scanner.scan())
        let board = Board(model: model, search: .constant(""), showApps: .constant(false), snapshot: true)
            .frame(width: 980)
            .fixedSize(horizontal: false, vertical: true)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        png(board, scale: 1, to: path)
    }

    static func iconset(to folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            png(Icon(), scale: CGFloat(size) / 1024, to: "\(folder)/icon_\(size)x\(size).png")
            png(Icon(), scale: CGFloat(size * 2) / 1024, to: "\(folder)/icon_\(size)x\(size)@2x.png")
        }
    }
}

private struct Icon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 185, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.36, blue: 0.98), Color(red: 0.10, green: 0.09, blue: 0.22)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 824, height: 824)
            .overlay {
                Image(systemName: "powerplug.fill").font(.system(size: 430, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 1024, height: 1024)
    }
}
