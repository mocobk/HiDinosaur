import Foundation

/// Locates bundled resources (3D models) for the app, the E2E runner and tests.
///
/// Resolution order:
/// 1. `HIDINOSAUR_MODELS_DIR` environment variable (used by tests / CI).
/// 2. `<AppBundle>/Contents/Resources/Models` (shipping app).
/// 3. The package source tree (`Sources/HiDinosaurCore/Resources/Models`), so that
///    `swift test`, the E2E runner and the probe tool work without a bundle.
public enum ResourceLocator {
    public static let modelsEnvKey = "HIDINOSAUR_MODELS_DIR"

    /// Every directory that may hold model files, in resolution order.
    ///
    /// `Models` holds the part-based Gobkit pack; `ModelsHD` holds the single-shell
    /// high-detail models. Both are searched so that `modelURL(named:)` can find a file in
    /// either without the caller needing to know which kind of model it is.
    public static func modelDirectories() -> [URL] {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment[modelsEnvKey], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        let main = Bundle.main
        if let res = main.resourceURL {
            candidates.append(res.appendingPathComponent("Models"))
            candidates.append(res.appendingPathComponent("ModelsHD"))
            candidates.append(res.appendingPathComponent("HiDinosaurCore.bundle/Models"))
            candidates.append(res.appendingPathComponent("HiDinosaurCore.bundle/ModelsHD"))
        }
        candidates.append(main.bundleURL.appendingPathComponent("Contents/Resources/Models"))
        candidates.append(main.bundleURL.appendingPathComponent("Contents/Resources/ModelsHD"))
        // Source-tree fallback: this file lives at <pkg>/Sources/HiDinosaurCore/Support/ResourceLocator.swift
        if main.bundleURL.pathExtension == "app" { return candidates }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Support
            .deletingLastPathComponent()   // HiDinosaurCore
            .deletingLastPathComponent()   // Sources
        candidates.append(sourceRoot.appendingPathComponent("HiDinosaurCore/Resources/Models"))
        candidates.append(sourceRoot.appendingPathComponent("HiDinosaurCore/Resources/ModelsHD"))
        return candidates
    }

    public static func modelsDirectory() -> URL? {
        modelDirectories().first { isModelDirectory($0) }
    }

    public static func modelURL(named fileName: String) -> URL? {
        for dir in modelDirectories() {
            let url = dir.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Directories that may hold roar audio files, in resolution order. Mirrors the model
    /// lookup: bundled `Sounds` first, source tree as the development fallback.
    public static func soundDirectories() -> [URL] {
        var candidates: [URL] = []
        let main = Bundle.main
        if let res = main.resourceURL {
            candidates.append(res.appendingPathComponent("Sounds"))
            candidates.append(res.appendingPathComponent("HiDinosaurCore.bundle/Sounds"))
        }
        candidates.append(main.bundleURL.appendingPathComponent("Contents/Resources/Sounds"))
        if main.bundleURL.pathExtension == "app" { return candidates }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Support
            .deletingLastPathComponent()   // HiDinosaurCore
            .deletingLastPathComponent()   // Sources
        candidates.append(sourceRoot.appendingPathComponent("HiDinosaurCore/Resources/Sounds"))
        return candidates
    }

    public static func soundURL(named fileName: String) -> URL? {
        for dir in soundDirectories() {
            for ext in ["wav", "m4a", "caf", "aiff"] {
                let url = dir.appendingPathComponent("\(fileName).\(ext)")
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    private static func isModelDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let probe = url.appendingPathComponent("gen-trex.glb")
        return FileManager.default.fileExists(atPath: probe.path)
    }
}
