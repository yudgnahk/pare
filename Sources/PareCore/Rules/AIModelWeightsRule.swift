import Foundation

/// Downloaded AI models: Hugging Face and Ollama stores, and weight files in Application Support.
/// Explain-only: a model may take hours to fetch again, so the tool that owns it should remove it.
public struct AIModelWeightsRule: ScanRule {
    public let id = "ai-model-weights"
    public let title = "AI Models"
    public let reason = "Downloaded AI model"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.8

    public static let defaultMinimumBytes: Int64 = 500 * 1024 * 1024
    /// A single weight file below this is not counted toward its folder.
    public static let defaultWeightFileMinimumBytes: Int64 = 100 * 1024 * 1024
    public static let maxFindings = 5
    static let appSupportMaxDepth = 4
    static let appSupportEntryBudget = 20_000
    static let weightExtensions: Set<String> = ["safetensors", "gguf", "ggml", "pth", "ckpt", "onnx"]

    public static let huggingFaceAction = "Remove models you no longer use with `huggingface-cli delete-cache`"
    public static let ollamaAction = "Remove models you no longer use with `ollama rm <model>`"
    public static let appAction = "Remove models you no longer use in the app that downloaded them"

    private let environment: [String: String]
    private let minimumBytes: Int64
    private let weightFileMinimumBytes: Int64

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        minimumBytes: Int64 = defaultMinimumBytes,
        weightFileMinimumBytes: Int64 = defaultWeightFileMinimumBytes
    ) {
        self.environment = environment
        self.minimumBytes = minimumBytes
        self.weightFileMinimumBytes = weightFileMinimumBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    private struct Candidate {
        let url: URL
        let bytes: Int64
        let isComplete: Bool
        let headline: String
        let action: String
    }

    public func customScan(environment scan: ScanEnvironment) async -> [ScanFinding]? {
        let home = scan.homeDirectory
        var seen = Set<String>()
        var candidates: [Candidate] = []
        func add(_ url: URL, bytes: Int64, complete: Bool, headline: String, action: String) {
            guard bytes >= minimumBytes, seen.insert(url.resolvingSymlinksInPath().standardizedFileURL.path).inserted else { return }
            candidates.append(Candidate(url: url, bytes: bytes, isComplete: complete, headline: headline, action: action))
        }

        for hub in huggingFaceHubs(home: home) where !Task.isCancelled {
            for model in Self.directories(in: hub) where model.lastPathComponent.hasPrefix("models--") {
                let sized = scan.sizeIndex.directorySizeResult(url: model)
                add(model, bytes: sized.bytes, complete: sized.isComplete,
                    headline: "Hugging Face model \"\(Self.huggingFaceName(model.lastPathComponent))\"",
                    action: Self.huggingFaceAction)
            }
        }
        for store in ollamaStores(home: home) where !Task.isCancelled {
            let sized = scan.sizeIndex.directorySizeResult(url: store)
            add(store, bytes: sized.bytes, complete: sized.isComplete, headline: "Ollama models", action: Self.ollamaAction)
        }
        let appSupport = home.appending(path: "Library/Application Support")
        for (folder, bytes) in weightFolders(under: appSupport) where !Task.isCancelled {
            let owner = folder.path.dropFirst(appSupport.path.count + 1).split(separator: "/").first.map(String.init)
                ?? folder.lastPathComponent
            add(folder, bytes: bytes, complete: true, headline: "Model files of \"\(owner)\"", action: Self.appAction)
        }

        let sorted = candidates.sorted { ($0.bytes, $1.url.path) > ($1.bytes, $0.url.path) }
        let shown = sorted.prefix(Self.maxFindings)
        let hidden = sorted.count - shown.count
        return shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            return ScanFinding(
                category: category,
                riskLevel: riskLevel,
                reason: "\(entry.headline)\(more) — \(entry.action)",
                path: entry.url.path,
                sizeBytes: entry.bytes,
                lastUsed: nil,
                confidence: confidence,
                annotations: [.explainOnly(action: entry.action)],
                isSizeComplete: entry.isComplete
            )
        }
    }

    /// `HF_HUB_CACHE`, `HF_HOME/hub`, `XDG_CACHE_HOME/huggingface/hub` and the default, absolute values only.
    func huggingFaceHubs(home: URL) -> [URL] {
        [
            absolute("HF_HUB_CACHE"),
            absolute("HF_HOME")?.appending(path: "hub"),
            absolute("XDG_CACHE_HOME")?.appending(path: "huggingface/hub"),
            home.appending(path: ".cache/huggingface/hub"),
        ].compactMap { $0 }
    }

    func ollamaStores(home: URL) -> [URL] {
        [absolute("OLLAMA_MODELS"), home.appending(path: ".ollama/models")]
            .compactMap { $0 }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func absolute(_ key: String) -> URL? {
        guard let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
              value.hasPrefix("/"), value.count > 1 else { return nil }
        return URL(fileURLWithPath: value)
    }

    /// `models--org--name` → `org/name`.
    static func huggingFaceName(_ folder: String) -> String {
        folder.dropFirst("models--".count).components(separatedBy: "--").joined(separator: "/")
    }

    static func directories(in url: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
        return children.filter {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }

    /// Folders holding weight files of at least `weightFileMinimumBytes`, with those files' total; a bounded walk.
    func weightFolders(under root: URL) -> [(URL, Int64)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var totals: [String: Int64] = [:]
        var visited = 0
        while let url = walker.nextObject() as? URL, visited < Self.appSupportEntryBudget, !Task.isCancelled {
            visited += 1
            if walker.level >= Self.appSupportMaxDepth { walker.skipDescendants() }
            guard Self.weightExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map(Int64.init),
                  size >= weightFileMinimumBytes else { continue }
            totals[url.deletingLastPathComponent().path, default: 0] += size
        }
        return totals.sorted { $0.key < $1.key }.map { (URL(fileURLWithPath: $0.key), $0.value) }
    }
}
