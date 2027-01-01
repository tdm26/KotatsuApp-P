import SwiftUI
import UniformTypeIdentifiers

/// Comics dragged onto the app from Finder on a Mac, or from Files next to it on an iPad.
struct ComicDrop: ViewModifier {
    let onFiles: @MainActor ([URL]) async -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.data, .folder], isTargeted: $isTargeted) { providers in
                Task { @MainActor in
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString)", isDirectory: true)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    var files: [URL] = []
                    for provider in providers {
                        if let file = await Self.copy(provider, to: folder) { files.append(file) }
                    }
                    // The copies are needed until they are in the app.
                    await onFiles(files)
                }
                return true
            }
            .overlay {
                if isTargeted {
                    Label("Drop to add to your own comics", systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .allowsHitTesting(false)
                }
            }
    }

    /// What's dropped is only there until the system's callback ends, so it's copied first.
    private static func copy(_ provider: NSItemProvider, to folder: URL) async -> URL? {
        let types = provider.registeredTypeIdentifiers
        guard let type = types.first(where: { UTType($0)?.conforms(to: .folder) == true })
            ?? types.first(where: { UTType($0)?.conforms(to: .data) == true && $0 != UTType.fileURL.identifier }) else { return nil }
        let name = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { return continuation.resume(returning: nil) }
                // Each in a folder of its own, because two can have the same name.
                let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let target = place.appendingPathComponent(fileName(url.lastPathComponent, suggested: name), isDirectory: url.hasDirectoryPath)
                do {
                    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: target)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// The name it had where it came from. That one often lacks the ending, and the copy can have a made-up name.
    nonisolated static func fileName(_ copy: String, suggested: String?) -> String {
        guard let suggested = suggested?.replacingOccurrences(of: "/", with: "-"), !suggested.isEmpty else { return copy }
        let ending = (copy as NSString).pathExtension
        return ending.isEmpty || suggested.lowercased().hasSuffix("." + ending.lowercased()) ? suggested : "\(suggested).\(ending)"
    }
}
