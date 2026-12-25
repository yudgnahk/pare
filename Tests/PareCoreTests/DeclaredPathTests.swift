import XCTest
@testable import PareCore

/// The one reading of "a folder named by an environment variable".
final class DeclaredPathTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/someone")

    func testOnlyAbsoluteFoldersBelowTheTopLevelAreAccepted() {
        let rejected: [String?] = [nil, "", "  ", "lima-home", "~/.lima", "/", "/data", "/Users/someone", "/Users/someone/"]
        for value in rejected {
            XCTAssertNil(ScanPolicy.declaredPath(value, home: home), value ?? "nil")
        }
        XCTAssertEqual(ScanPolicy.declaredPath("/Volumes/VMs/lima", home: home)?.path, "/Volumes/VMs/lima")
    }

    func testValueIsTrimmedAndStandardized() {
        XCTAssertEqual(ScanPolicy.declaredPath(" /Volumes/VMs/a/../lima\n", home: home)?.path, "/Volumes/VMs/lima")
        XCTAssertNil(ScanPolicy.declaredPath("/Users/someone/x/..", home: home))
    }

    func testAnyFolderAlsoAcceptsHomeAndTopLevelPaths() {
        for value in ["/models", "/Users/someone", "/Volumes/AI/hf"] {
            XCTAssertEqual(ScanPolicy.declaredPath(value, home: home, acceptsAnyFolder: true)?.path, value)
        }
        for value in ["/", "relative/hf", "~/hf"] {
            XCTAssertNil(ScanPolicy.declaredPath(value, home: home, acceptsAnyFolder: true), value)
        }
    }

    func testModelStoresInHomeOrAtTheTopLevelAreStillSearched() {
        let rule = AIModelWeightsRule(environment: ["HF_HOME": "/models", "HF_HUB_CACHE": home.path])
        XCTAssertEqual(rule.huggingFaceHubs(home: home).map(\.path), [
            "/Users/someone", "/models/hub", "/Users/someone/.cache/huggingface/hub",
        ])
    }
}
