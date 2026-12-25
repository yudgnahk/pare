import XCTest
@testable import PareCore

/// Lima, Colima, minikube, Podman and desktop-hypervisor VMs are reported with the owning tool's delete advice, never cleaned.
final class VMDiskImagesRuleTests: XCTestCase {

    private static let diskBytes = 64 * 1024

    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }

    override func setUpWithError() throws {
        // Canonical `/private/var/…` spelling, as directory listings report it.
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_vmdisks_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeDisk(_ relative: String, under base: URL? = nil) throws {
        let url = (base ?? home).appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xA5, count: Self.diskBytes).write(to: url)
    }

    private func scan(
        environment: [String: String] = [:],
        minimumReportedBytes: Int64 = 1
    ) async throws -> [ScanFinding] {
        let rule = VMDiskImagesRule(environment: environment, minimumReportedBytes: minimumReportedBytes)
        let findings = await rule.customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings, "a custom-scan rule must answer non-nil")
    }

    private func action(_ finding: ScanFinding) -> String? {
        finding.annotations.lazy.compactMap { annotation -> String? in
            if case .explainOnly(let action) = annotation { return action }
            return nil
        }.first
    }

    // MARK: - Lima

    func testEmptyHomeReportsNothing() async throws {
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testLimaInstanceIsOneExplainOnlyFinding() async throws {
        try makeDisk(".lima/dev/diffdisk")
        try makeDisk(".lima/dev/basedisk")

        let findings = try await scan()

        XCTAssertEqual(findings.count, 1)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertEqual(finding.path, home.appending(path: ".lima/dev").path)
        XCTAssertGreaterThan(finding.sizeBytes, 0)
        XCTAssertTrue(finding.isSizeComplete)
        XCTAssertNotNil(finding.lastUsed)
        XCTAssertTrue(action(finding)?.contains("`limactl delete dev`") == true)
        XCTAssertTrue(finding.reason.hasPrefix("Lima VM \"dev\" disk — "))
        let brief = assertBrief(finding, kind: .vmDiskImages)
        XCTAssertEqual(brief?.title, "Lima VM \"dev\"")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatBytes(finding.sizeBytes))
        XCTAssertEqual(finding.noteButton, .copyCommand("limactl delete dev"))
    }

    func testNamesUnsafeInAShellGetNoCommand() async throws {
        let names = ["my vm", "it's", "a;b", "$(id)", "line\nbreak", "-rf"]
        for name in names { try makeDisk(".lima/\(name)/diffdisk") }
        try makeDisk(".minikube/machines/a b/disk.qcow2")
        try makeDisk(".local/share/containers/podman/machine/applehv/x y-arm64.raw")
        try makeDisk(".config/containers/podman/machine/applehv/x y.json")

        let findings = try await scan()

        XCTAssertEqual(findings.count, names.count + 2, "\(findings.map(\.path))")
        for finding in findings {
            assertBrief(finding, kind: .vmDiskImages, namedTitle: true)
            XCTAssertNil(finding.noteButton, "no command, and never Finder on a tool-managed disk: \(finding.path)")
            XCTAssertTrue(action(finding)?.contains("`") == true, "the CLI text still names the command")
        }
    }

    func testLimaInternalAndDisklessFoldersAreIgnored() async throws {
        try makeDisk(".lima/_config/diffdisk")
        try makeDisk(".lima/_cache/basedisk")
        try FileManager.default.createDirectory(at: home.appending(path: ".lima/empty"), withIntermediateDirectories: true)
        try makeDisk(".lima/notes/readme.txt")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testLimaSharedDataDisk() async throws {
        try makeDisk(".lima/_disks/data1/datadisk")

        let findings = try await scan()

        XCTAssertEqual(findings.map(\.path), [home.appending(path: ".lima/_disks/data1").path])
        XCTAssertTrue(findings.first.flatMap(action)?.contains("`limactl disk delete data1`") == true)
    }

    // MARK: - Colima

    func testColimaDefaultProfile() async throws {
        try makeDisk(".colima/_lima/colima/diffdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertTrue(finding.reason.hasPrefix("Colima VM disk — "))
        XCTAssertEqual(action(finding), "Run `colima delete` if you no longer need it")
    }

    func testColimaNamedProfile() async throws {
        try makeDisk(".colima/_lima/colima-work/diffdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertTrue(finding.reason.hasPrefix("Colima VM \"work\" disk — "))
        XCTAssertEqual(action(finding), "Run `colima delete -p work` if you no longer need it")
    }

    func testLegacyColimaUnderLimaHome() async throws {
        try makeDisk(".lima/colima/diffdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(action(finding), "Run `colima delete` if you no longer need it")
    }

    func testColimaDataDiskWarnsAgainstFinder() async throws {
        try makeDisk(".colima/_lima/_disks/colima/datadisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertTrue(finding.reason.hasPrefix("Colima container data disk — "))
        XCTAssertTrue(action(finding)?.contains("never in Finder") == true)
        let brief = assertBrief(finding, kind: .vmDiskImages)
        XCTAssertEqual(brief?.title, "Colima container data")
        XCTAssertEqual(brief?.secondLine, "Remove containers with Colima, never in Finder.")
        XCTAssertNil(finding.noteButton)
    }

    func testColimaHomeFromEnvironment() async throws {
        let colimaHome = tmp.appending(path: "colima-home")
        try makeDisk("_lima/colima/diffdisk", under: colimaHome)

        let findings = try await scan(environment: ["COLIMA_HOME": colimaHome.path])

        XCTAssertEqual(findings.map(\.path), [colimaHome.appending(path: "_lima/colima").path])
    }

    func testColimaUnderDefaultConfigHome() async throws {
        try makeDisk(".config/colima/_lima/colima/diffdisk")

        let findings = try await scan()

        XCTAssertEqual(findings.map(\.path), [home.appending(path: ".config/colima/_lima/colima").path])
        XCTAssertEqual(findings.first.flatMap(action), "Run `colima delete` if you no longer need it")
    }

    func testColimaUnderXDGConfigHome() async throws {
        let configHome = tmp.appending(path: "xdg-config")
        try makeDisk("colima/_lima/colima-work/diffdisk", under: configHome)

        let findings = try await scan(environment: ["XDG_CONFIG_HOME": configHome.path])

        XCTAssertEqual(findings.map(\.path), [configHome.appending(path: "colima/_lima/colima-work").path])
        XCTAssertEqual(findings.first.flatMap(action), "Run `colima delete -p work` if you no longer need it")
    }

    func testRelativeXDGConfigHomeIsIgnored() async throws {
        let findings = try await scan(environment: ["XDG_CONFIG_HOME": "xdg-config"])
        XCTAssertTrue(findings.isEmpty)
    }

    // MARK: - minikube

    private func makeMinikubeProfile(_ name: String) throws {
        try FileManager.default.createDirectory(
            at: home.appending(path: ".minikube/profiles/\(name)"), withIntermediateDirectories: true
        )
    }

    func testMinikubeDefaultProfile() async throws {
        try makeMinikubeProfile("minikube")
        try makeDisk(".minikube/machines/minikube/minikube.rawdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertEqual(finding.path, home.appending(path: ".minikube/machines/minikube").path)
        XCTAssertEqual(action(finding), "Run `minikube delete`")
        XCTAssertEqual(finding.noteButton, .copyCommand("minikube delete"))
        XCTAssertEqual(assertBrief(finding, kind: .vmDiskImages)?.title, "minikube cluster \"minikube\"")
    }

    func testMinikubeNamedProfile() async throws {
        try makeMinikubeProfile("dev")
        try makeDisk(".minikube/machines/dev/disk.qcow2")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(action(finding), "Run `minikube delete -p dev`")
        XCTAssertEqual(finding.noteButton, .copyCommand("minikube delete -p dev"))
    }

    func testMinikubeExtraNodeNamesItsClusterAndNode() async throws {
        try makeMinikubeProfile("minikube")
        try makeDisk(".minikube/machines/minikube-m02/minikube-m02.rawdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertTrue(finding.reason.hasPrefix("minikube cluster \"minikube\" node m02 disk — "))
        XCTAssertEqual(action(finding), "Run `minikube node delete m02 -p minikube`")
        XCTAssertEqual(finding.noteButton, .copyCommand("minikube node delete m02 -p minikube"))
    }

    func testMinikubeProfileNamedLikeANodeStaysAProfile() async throws {
        try makeMinikubeProfile("minikube")
        try makeMinikubeProfile("minikube-m02")
        try makeDisk(".minikube/machines/minikube-m02/disk.rawdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(action(finding), "Run `minikube delete -p minikube-m02`")
    }

    func testMinikubeNodeWithoutClusterProfileKeepsFolderName() async throws {
        try makeDisk(".minikube/machines/dev-m03/disk.rawdisk")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(action(finding), "Run `minikube delete -p dev-m03`")
    }

    func testMinikubeDockerDriverProfileHasNoDisk() async throws {
        try makeDisk(".minikube/machines/dockerprof/config.json")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testMinikubeHomeGetsDotMinikubeAppended() async throws {
        let declared = tmp.appending(path: "mk")
        try FileManager.default.createDirectory(
            at: declared.appending(path: ".minikube/profiles/minikube"), withIntermediateDirectories: true
        )
        try makeDisk(".minikube/machines/minikube/minikube.rawdisk", under: declared)

        let findings = try await scan(environment: ["MINIKUBE_HOME": declared.path])

        XCTAssertEqual(findings.map(\.path), [declared.appending(path: ".minikube/machines/minikube").path])
    }

    // MARK: - Podman

    private let podmanData = ".local/share/containers/podman/machine"
    private let podmanConfig = ".config/containers/podman/machine"

    func testPodmanAppleHVDiskNamedFromConfig() async throws {
        try makeDisk("\(podmanData)/applehv/podman-machine-default-arm64.raw")
        try makeDisk("\(podmanConfig)/applehv/podman-machine-default.json")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, home.appending(path: "\(podmanData)/applehv/podman-machine-default-arm64.raw").path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertGreaterThan(finding.sizeBytes, 0)
        XCTAssertTrue(finding.reason.hasPrefix("Podman machine \"podman-machine-default\" disk — "))
        XCTAssertEqual(action(finding), "Run `podman machine rm podman-machine-default` if you no longer need it")
        XCTAssertEqual(finding.noteButton, .copyCommand("podman machine rm podman-machine-default"))
        XCTAssertEqual(assertBrief(finding, kind: .vmDiskImages)?.title, "Podman VM \"podman-machine-default\"")
    }

    private func writePodmanConfig(_ relative: String, imagePath: String?) throws {
        let url = home.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = imagePath.map { "{\"Name\":\"x\",\"ImagePath\":{\"Path\":\"\($0)\"}}" } ?? "{}"
        try Data(body.utf8).write(to: url)
    }

    func testPodmanArchSuffixedNameIsNotClaimedByShorterMachine() async throws {
        try makeDisk("\(podmanData)/applehv/dev-arm64.raw")
        try makeDisk("\(podmanData)/applehv/dev-arm64-arm64.raw")
        try makeDisk("\(podmanConfig)/applehv/dev.json")
        try makeDisk("\(podmanConfig)/applehv/dev-arm64.json")

        let findings = try await scan()
        let actions = Dictionary(uniqueKeysWithValues: findings.map { (URL(fileURLWithPath: $0.path).lastPathComponent, action($0)) })

        XCTAssertEqual(actions["dev-arm64.raw"], "Run `podman machine rm dev` if you no longer need it")
        XCTAssertEqual(actions["dev-arm64-arm64.raw"], "Run `podman machine rm dev-arm64` if you no longer need it")
    }

    func testPodmanOtherMachineDiskIsNotClaimedByNamePrefix() async throws {
        try makeDisk("\(podmanData)/applehv/dev-test-arm64.raw")
        try makeDisk("\(podmanConfig)/applehv/dev.json")

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertEqual(findings.count, 1)
        XCTAssertFalse(action(finding)?.contains("podman machine rm") == true)
        XCTAssertEqual(action(finding), "No Podman machine config found for this disk; check `podman machine ls`")
        XCTAssertTrue(finding.reason.hasPrefix("Podman machine disk \"dev-test-arm64.raw\" — "))
    }

    func testPodmanRecordedImagePathWinsOverName() async throws {
        try makeDisk("\(podmanData)/applehv/dev-test-arm64.raw")
        let disk = home.appending(path: "\(podmanData)/applehv/dev-test-arm64.raw").path
        try writePodmanConfig("\(podmanConfig)/applehv/dev.json", imagePath: nil)
        try writePodmanConfig("\(podmanConfig)/applehv/dev-test.json", imagePath: disk)

        let findings = try await scan()
        XCTAssertEqual(findings.first.flatMap(action), "Run `podman machine rm dev-test` if you no longer need it")
    }

    func testPodmanRecordedImagePathOverridesArchMatch() async throws {
        try makeDisk("\(podmanData)/applehv/dev-arm64.raw")
        let disk = home.appending(path: "\(podmanData)/applehv/dev-arm64.raw").path
        try writePodmanConfig("\(podmanConfig)/applehv/dev.json", imagePath: "/elsewhere/dev.raw")
        try writePodmanConfig("\(podmanConfig)/applehv/dev-arm64.json", imagePath: disk)

        let findings = try await scan()
        XCTAssertEqual(findings.first.flatMap(action), "Run `podman machine rm dev-arm64` if you no longer need it")
    }

    /// A config that records another disk owns only that disk, so `rm foo` here would delete a live machine.
    func testPodmanConfigRecordingAnotherDiskIsNotMatchedByName() async throws {
        try makeDisk("\(podmanData)/applehv/foo-arm64.raw")
        try makeDisk("\(podmanData)/applehv/foo-new.raw")
        let live = home.appending(path: "\(podmanData)/applehv/foo-new.raw").path
        try writePodmanConfig("\(podmanConfig)/applehv/foo.json", imagePath: live)

        let findings = try await scan()
        let actions = Dictionary(uniqueKeysWithValues: findings.map { (URL(fileURLWithPath: $0.path).lastPathComponent, action($0)) })

        XCTAssertEqual(actions["foo-new.raw"], "Run `podman machine rm foo` if you no longer need it")
        XCTAssertEqual(actions["foo-arm64.raw"], "No Podman machine config found for this disk; check `podman machine ls`")
    }

    func testPodmanVersion4ImageSuffixMatches() async throws {
        try makeDisk("\(podmanData)/qemu/dev_fedora-coreos-39-qemu.aarch64.qcow2")
        try makeDisk("\(podmanConfig)/qemu/dev.json")

        let findings = try await scan()
        XCTAssertEqual(findings.first.flatMap(action), "Run `podman machine rm dev` if you no longer need it")
    }

    func testPodmanQemuQcow2() async throws {
        try makeDisk("\(podmanData)/qemu/work-amd64.qcow2")
        try makeDisk("\(podmanConfig)/qemu/work.json")

        let findings = try await scan()
        XCTAssertEqual(findings.map(\.path), [home.appending(path: "\(podmanData)/qemu/work-amd64.qcow2").path])
        XCTAssertEqual(findings.first.flatMap(action), "Run `podman machine rm work` if you no longer need it")
    }

    func testPodmanWithoutConfigNamesNoMachine() async throws {
        try makeDisk("\(podmanData)/libkrun/build-arm64.raw")

        let findings = try await scan()
        XCTAssertEqual(
            findings.first.flatMap(action), "No Podman machine config found for this disk; check `podman machine ls`"
        )
        XCTAssertEqual(findings.first?.noteButton, .copyCommand("podman machine ls"))
        XCTAssertEqual(findings.first?.brief?.title, "Podman disk \"build-arm64.raw\"")
    }

    func testPodmanCacheAndNonDiskFilesAreIgnored() async throws {
        try makeDisk("\(podmanData)/applehv/cache/fedora-coreos.raw")
        try makeDisk("\(podmanData)/applehv/dev.ign")
        try makeDisk("\(podmanData)/applehv/dev-arm64.raw.zst")
        try makeDisk("\(podmanData)/hyperv/dev.raw")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testPodmanSmallDiskIsDropped() async throws {
        try makeDisk("\(podmanData)/applehv/dev-arm64.raw")

        let findings = try await scan(minimumReportedBytes: 1024 * 1024)
        XCTAssertTrue(findings.isEmpty)
    }

    func testPodmanSymlinkedDiskAndProviderAreSkipped() async throws {
        try makeDisk("real.raw", under: tmp)
        try makeDisk("elsewhere/qemu/dev-amd64.qcow2", under: tmp)
        let data = home.appending(path: podmanData)
        try FileManager.default.createDirectory(at: data.appending(path: "applehv"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: data.appending(path: "applehv/dev-arm64.raw"), withDestinationURL: tmp.appending(path: "real.raw")
        )
        try FileManager.default.createSymbolicLink(
            at: data.appending(path: "qemu"), withDestinationURL: tmp.appending(path: "elsewhere/qemu")
        )

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testPodmanUnderXDGDataHome() async throws {
        let dataHome = tmp.appending(path: "xdg-data")
        let configHome = tmp.appending(path: "xdg-config")
        try makeDisk("containers/podman/machine/applehv/team-vm-arm64.raw", under: dataHome)
        try makeDisk("containers/podman/machine/applehv/team-vm.json", under: configHome)

        let findings = try await scan(environment: ["XDG_DATA_HOME": dataHome.path, "XDG_CONFIG_HOME": configHome.path])

        XCTAssertEqual(findings.map(\.path), [dataHome.appending(path: "containers/podman/machine/applehv/team-vm-arm64.raw").path])
        XCTAssertEqual(findings.first.flatMap(action), "Run `podman machine rm team-vm` if you no longer need it")
    }

    func testPodmanRelativeXDGDataHomeIsIgnored() async throws {
        let findings = try await scan(environment: ["XDG_DATA_HOME": "xdg-data"])
        XCTAssertTrue(findings.isEmpty)
    }

    // MARK: - Gates

    func testMinimumSizeDropsSmallDisks() async throws {
        try makeDisk(".lima/dev/diffdisk")

        let findings = try await scan(minimumReportedBytes: 1024 * 1024)
        XCTAssertTrue(findings.isEmpty)
    }

    func testSymlinkedInstanceFolderIsSkipped() async throws {
        let elsewhere = tmp.appending(path: "elsewhere/dev")
        try makeDisk("diffdisk", under: elsewhere)
        try FileManager.default.createDirectory(at: home.appending(path: ".lima"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".lima/dev"), withDestinationURL: elsewhere)

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testSymlinkedDiskFileIsSkipped() async throws {
        try makeDisk("real-diffdisk", under: tmp)
        try FileManager.default.createDirectory(at: home.appending(path: ".lima/dev"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".lima/dev/diffdisk"), withDestinationURL: tmp.appending(path: "real-diffdisk")
        )

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    // MARK: - Desktop VM bundles

    func testDesktopVMBundlesAreReportedPerVendor() async throws {
        try makeDisk("Parallels/Windows 11.pvm/harddisk.hdd/data.hds")
        try makeDisk("Library/Containers/com.utmapp.UTM/Data/Documents/Debian.utm/Data/disk.qcow2")
        try makeDisk("Documents/Virtual Machines.localized/Win10.vmwarevm/Win10.vmdk")

        let findings = try await scan()
        let byPath = Dictionary(uniqueKeysWithValues: findings.map { ($0.path, $0) })

        let parallels = try XCTUnwrap(byPath[home.appending(path: "Parallels/Windows 11.pvm").path])
        XCTAssertEqual(parallels.category, .diagnostics)
        XCTAssertEqual(parallels.riskLevel, .advanced)
        XCTAssertGreaterThan(parallels.sizeBytes, 0)
        XCTAssertTrue(parallels.reason.hasPrefix("Parallels VM \"Windows 11\" — "))
        XCTAssertEqual(action(parallels), "Delete it from Parallels Desktop if you no longer need it")
        XCTAssertEqual(assertBrief(parallels, kind: .vmDiskImages, namedTitle: true)?.title, "Parallels VM \"Windows 11\"")
        XCTAssertEqual(parallels.noteButton, .openApp(bundleID: "com.parallels.desktop.console", name: "Parallels"))

        let utm = try XCTUnwrap(byPath[home.appending(path: "Library/Containers/com.utmapp.UTM/Data/Documents/Debian.utm").path])
        XCTAssertTrue(utm.reason.hasPrefix("UTM VM \"Debian\" — "))
        XCTAssertEqual(action(utm), "Delete it in UTM if you no longer need it")
        XCTAssertEqual(utm.noteButton, .openApp(bundleID: "com.utmapp.UTM", name: "UTM"))

        let fusion = try XCTUnwrap(byPath[home.appending(path: "Documents/Virtual Machines.localized/Win10.vmwarevm").path])
        XCTAssertTrue(fusion.reason.hasPrefix("VMware Fusion VM \"Win10\" — "))
        XCTAssertEqual(action(fusion), "Delete it in VMware Fusion if you no longer need it")
        XCTAssertEqual(fusion.noteButton, .openApp(bundleID: "com.vmware.fusion", name: "VMware Fusion"))
        XCTAssertEqual(findings.count, 3)
    }

    func testFusionUnlocalizedLibraryIsSearched() async throws {
        try makeDisk("Documents/Virtual Machines/Ubuntu.vmwarevm/disk.vmdk")

        let findings = try await scan()
        XCTAssertEqual(findings.map(\.path), [home.appending(path: "Documents/Virtual Machines/Ubuntu.vmwarevm").path])
    }

    func testSymlinkedFusionLibraryIsReportedOnce() async throws {
        try makeDisk("Documents/Virtual Machines.localized/Win.vmwarevm/disk.vmdk")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: "Documents/Virtual Machines"),
            withDestinationURL: home.appending(path: "Documents/Virtual Machines.localized")
        )

        let findings = try await scan()
        XCTAssertEqual(findings.map(\.path), [home.appending(path: "Documents/Virtual Machines.localized/Win.vmwarevm").path])
    }

    func testSmallDesktopVMBundleIsDropped() async throws {
        try makeDisk("Parallels/Tiny.pvm/config.pvs")

        let findings = try await scan(minimumReportedBytes: 1024 * 1024)
        XCTAssertTrue(findings.isEmpty)
    }

    func testSymlinkedDesktopVMBundleIsSkipped() async throws {
        try makeDisk("elsewhere/Real.pvm/data.hds", under: tmp)
        try FileManager.default.createDirectory(at: home.appending(path: "Parallels"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: "Parallels/Real.pvm"), withDestinationURL: tmp.appending(path: "elsewhere/Real.pvm")
        )

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testNonBundleFoldersInVMLibrariesAreIgnored() async throws {
        try makeDisk("Parallels/Shared/notes.hds")
        try makeDisk("Parallels/Old.utm/disk.qcow2")
        try makeDisk("Parallels/Nested/Deep.pvm/data.hds")
        try makeDisk("Parallels/file.pvm")
        try makeDisk("Library/Containers/com.utmapp.UTM/Data/Documents/Inbox/disk.qcow2")
        try makeDisk("Documents/Virtual Machines.localized/Win.pvm/data.hds")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    // MARK: - Environment roots

    func testLimaHomeAddsASecondRoot() async throws {
        let limaHome = tmp.appending(path: "lima-home")
        try makeDisk(".lima/dev/diffdisk")
        try makeDisk("build/diffdisk", under: limaHome)

        let findings = try await scan(environment: ["LIMA_HOME": limaHome.path])

        XCTAssertEqual(Set(findings.map(\.path)), [
            home.appending(path: ".lima/dev").path,
            limaHome.appending(path: "build").path,
        ])
    }

    func testLimaHomeEqualToDefaultIsReportedOnce() async throws {
        try makeDisk(".lima/dev/diffdisk")

        let findings = try await scan(environment: ["LIMA_HOME": " \(home.appending(path: ".lima").path)/ \n"])
        XCTAssertEqual(findings.count, 1)
    }

    func testLimaHomeSymlinkedToDefaultIsReportedOnce() async throws {
        try makeDisk(".lima/dev/diffdisk")
        let link = tmp.appending(path: "lima-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.appending(path: ".lima"))

        let findings = try await scan(environment: ["LIMA_HOME": link.path])

        XCTAssertEqual(findings.map(\.path), [home.appending(path: ".lima/dev").path])
    }

    func testRelativeAndHomeEnvironmentValuesAreIgnored() {
        XCTAssertNil(ScanPolicy.declaredPath("lima-home", home: home))
        XCTAssertNil(ScanPolicy.declaredPath("~/.lima", home: home))
        XCTAssertNil(ScanPolicy.declaredPath(home.path, home: home))
        XCTAssertNil(ScanPolicy.declaredPath("/", home: home))
        XCTAssertNil(ScanPolicy.declaredPath(nil, home: home))
        XCTAssertNotNil(ScanPolicy.declaredPath("/Volumes/VMs/lima", home: home))
    }

    // MARK: - Safety and registration

    func testVMHomesAreNeverClean() {
        let cases: [(path: String, neverClean: Bool)] = [
            ("/Users/u/.lima/dev/diffdisk", true),
            ("/Users/u/.colima/x", true),
            ("/Users/u/.config/colima/_lima/colima/diffdisk", true),
            ("/Users/u/.config/other/x", false),
            ("/Users/u/.minikube/machines/m", true),
            ("/Users/u/Library/Caches/lima/x", false),
            ("/Users/u/.minikube/cache/x", false),
            ("/Users/u/.local/share/containers/podman/machine/applehv/dev-arm64.raw", true),
            ("/Users/u/.local/share/containers/storage/overlay/x", false),
            ("/Users/u/Library/Containers/com.utmapp.UTM/Data/Documents/Linux.utm", true),
            ("/Users/u/Documents/Virtual Machines.localized/Win.vmwarevm", true),
            ("/Users/u/Documents/Virtual Machines/Win.vmwarevm", true),
            ("/Users/u/Library/Containers/com.utmapp.UTM/Data/Library/Caches/x", false),
            ("/Users/u/Parallels/W.pvm/harddisk.hdd/x.hds", true),
            ("/Users/u/vms/Dev.utm/Data/disk.qcow2", true),
            ("/Users/u/vms/X.vmwarevm/disk.vmdk", true),
            ("/Users/u/Projects/app.utmost/x", false),
            ("/Users/u/Projects/pvm/x", false),
            ("/Users/u/Library/Caches/com.utmapp.UTM/x", false),
            ("/Users/u/vms/Ubuntu 22.04.utm/disk.qcow2", true),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isNeverCleanPath(URL(fileURLWithPath: testCase.path), customRoots: [], aiDataRoots: []),
                testCase.neverClean,
                testCase.path
            )
        }
    }

    func testRegisteredInDeveloperProfileOnly() {
        let id = VMDiskImagesRule().id
        XCTAssertEqual(id, "vm-disk-images")
        XCTAssertTrue(RuleCatalog.developer.contains { $0.id == id })
        XCTAssertTrue(RuleCatalog.all.contains { $0.id == id })
        XCTAssertFalse(RuleCatalog.baseline.contains { $0.id == id })
    }

    func testFindingsAreExcludedFromReclaimableTotals() async throws {
        try makeDisk(".lima/dev/diffdisk")
        let runner = ScanRunner(environment: ScanEnvironment(homeDirectory: home))

        let report = await runner.run(rules: [VMDiskImagesRule(environment: [:], minimumReportedBytes: 1)])

        XCTAssertEqual(report.findings.count, 1)
        XCTAssertEqual(report.totalReclaimableBytes, 0)
    }
}
