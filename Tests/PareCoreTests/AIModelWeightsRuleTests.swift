import XCTest
@testable import PareCore

/// Downloaded AI models are explained with the owning tool's remove command, never offered for cleanup.
final class AIModelWeightsRuleTests: XCTestCase {

    private static let megabyte = 1024 * 1024
    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_aimodels_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func write(_ relative: String, megabytes: Int, under base: URL? = nil) throws -> URL {
        let url = (base ?? home).appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: megabytes * Self.megabyte).write(to: url)
        return url
    }

    /// Thresholds scaled down: 2 MB per finding, 1 MB per weight file.
    private func rule(environment: [String: String] = [:]) -> AIModelWeightsRule {
        AIModelWeightsRule(
            environment: environment,
            minimumBytes: 2 * Int64(Self.megabyte),
            weightFileMinimumBytes: Int64(Self.megabyte)
        )
    }

    private func scan(environment: [String: String] = [:]) async throws -> [ScanFinding] {
        let findings = await rule(environment: environment).customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings)
    }

    func testHuggingFaceModelIsOneExplainOnlyFinding() async throws {
        try write(".cache/huggingface/hub/models--acme--tiny-llm/blobs/abc", megabytes: 3)

        let findings = try await scan()

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, home.appending(path: ".cache/huggingface/hub/models--acme--tiny-llm").path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertEqual(finding.reason, "Hugging Face model \"acme/tiny-llm\" — \(AIModelWeightsRule.huggingFaceAction)")
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: AIModelWeightsRule.huggingFaceAction), .noteAction(.copyCommand("hf cache rm model/acme/tiny-llm")),
        ])
        let brief = assertBrief(finding, kind: .aiModelWeights, namedTitle: true)
        XCTAssertEqual(brief?.title, "acme/tiny-llm")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatBytes(finding.sizeBytes))
    }

    func testHubFromHFHomeAndOllamaStoreAreReported() async throws {
        let custom = tmp.appending(path: "hf")
        try write("hub/models--x--y/blobs/a", megabytes: 3, under: custom)
        try write(".ollama/models/blobs/sha256-1", megabytes: 4)

        let findings = try await scan(environment: ["HF_HOME": custom.path])

        XCTAssertEqual(findings.map(\.path), [
            home.appending(path: ".ollama/models").path,
            custom.appending(path: "hub/models--x--y").path,
        ])
        let ollama = try XCTUnwrap(findings.first)
        XCTAssertEqual(ollama.annotationsWithoutBrief, [
            .explainOnly(action: AIModelWeightsRule.ollamaAction), .noteAction(.copyCommand("ollama list")),
        ])
        let brief = assertBrief(ollama, kind: .aiModelWeights)
        XCTAssertEqual(brief?.title, "Ollama models")
        XCTAssertEqual(brief?.secondLine, "Then `ollama rm` the ones you don't use.")
    }

    func testDatasetsAndSmallModelsAreNotReported() async throws {
        try write(".cache/huggingface/hub/datasets--a--b/blobs/a", megabytes: 3)
        try write(".cache/huggingface/hub/models--a--small/blobs/a", megabytes: 1)

        let findings = try await scan()

        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testRelativeEnvironmentPathsAreIgnored() {
        let rule = AIModelWeightsRule(environment: ["HF_HOME": "relative/hf", "OLLAMA_MODELS": "models"])
        XCTAssertEqual(rule.huggingFaceHubs(home: home), [home.appending(path: ".cache/huggingface/hub")])
        XCTAssertEqual(rule.ollamaStores(home: home), [])
    }

    func testHuggingFaceNameKeepsOrganisation() {
        XCTAssertEqual(AIModelWeightsRule.huggingFaceName("models--acme--tiny-llm"), "acme/tiny-llm")
        XCTAssertEqual(AIModelWeightsRule.huggingFaceName("models--gpt2"), "gpt2")
    }

    func testHuggingFaceCommandNamesTheModelOnlyWhenItIsSafeToPaste() {
        XCTAssertEqual(AIModelWeightsRule.huggingFaceCommand("models--gpt2"), "hf cache rm model/gpt2")
        XCTAssertNil(AIModelWeightsRule.huggingFaceCommand("models--acme--tiny llm;ls"))
    }

    func testWeightFilesInApplicationSupportAreGroupedByFolder() async throws {
        let appSupport = home.appending(path: "Library/Application Support")
        try write("Voicer/models/tts/voice.safetensors", megabytes: 2, under: appSupport)
        try write("Voicer/models/tts/voice.onnx", megabytes: 1, under: appSupport)
        try write("Voicer/models/tts/notes.txt", megabytes: 5, under: appSupport)
        let small = try write("Other/small.gguf", megabytes: 1, under: appSupport)
        try FileManager.default.removeItem(at: small)
        try Data(repeating: 1, count: 1024).write(to: small)

        let findings = try await scan()

        XCTAssertEqual(findings.map(\.path), [appSupport.appending(path: "Voicer/models/tts").path])
        XCTAssertEqual(findings.first?.reason, "Model files of \"Voicer\" — \(AIModelWeightsRule.appAction)")
        XCTAssertGreaterThanOrEqual(findings.first?.sizeBytes ?? 0, 3 * Int64(Self.megabyte))
    }

    func testCleanupEngineRefusesTheFinding() async throws {
        try write(".cache/huggingface/hub/models--acme--tiny-llm/blobs/abc", megabytes: 3)
        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("an AI model diagnostic must never reach the Trash: \(url.path)")
                return nil
            }
        )

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
    }
}
