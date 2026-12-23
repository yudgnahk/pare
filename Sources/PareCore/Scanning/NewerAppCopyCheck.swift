import Darwin
import Foundation

/// The macOS version and CPU an app has to suit to start here.
struct HostRuntime: Sendable {
    enum CPU: Sendable { case appleSilicon, intel }

    static let rosettaRuntimePath = "/Library/Apple/usr/libexec/oah/libRosettaRuntime"

    let systemVersion: [Int]
    /// Nil when the hardware could not be read.
    let cpu: CPU?
    let hasRosetta: Bool

    static func current() -> HostRuntime {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return HostRuntime(
            systemVersion: [version.majorVersion, version.minorVersion, version.patchVersion],
            cpu: currentCPU(),
            hasRosetta: FileManager.default.fileExists(atPath: rosettaRuntimePath)
        )
    }

    /// `hw.optional.arm64` names the real hardware even when this process itself runs under Rosetta.
    private static func currentCPU() -> CPU? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 { return value == 1 ? .appleSilicon : .intel }
        return errno == ENOENT ? .intel : nil
    }

    func canRun(_ slice: MachOArchitectures.Slice) -> Bool {
        switch cpu {
        case .appleSilicon: return slice.isPlainARM64 || (hasRosetta && slice.isPlainX86)
        case .intel: return slice.isPlainX86
        case nil: return false
        }
    }
}

/// Proves that a newer app copy can stand in for an older one on this Mac; anything unknown is no proof.
public struct NewerAppCopyCheck: Sendable {
    /// Newer copies whose signature is checked before giving up; each check can take the full timeout.
    private static let signatureCheckLimit = 2
    private static let quarantineBufferSize = 1024
    private static let userApprovedFlag: UInt32 = 0x40

    let host: HostRuntime
    let isSignatureIntact: @Sendable (URL) async -> Bool

    public static let system = NewerAppCopyCheck(host: .current(), isSignatureIntact: { await AppSignatureCheck().isIntact($0) })

    /// Nil when at least one of `newer` runs here and is intact.
    func refusal(forAnyOf newer: [InstalledAppCopy]) async -> OldAppCopyRefusal? {
        let runnable = newer.filter(canRun)
        guard !runnable.isEmpty else { return .newerCopyCannotRun }
        for copy in runnable.prefix(Self.signatureCheckLimit) where await isSignatureIntact(copy.url) { return nil }
        return .newerCopyNotIntact
    }

    private func canRun(_ copy: InstalledAppCopy) -> Bool {
        guard !Self.awaitsApproval(copy.url.path) else { return false }
        let minimums = copy.minimumSystemVersions.map(InstalledAppCopy.numericVersion)
        guard !minimums.isEmpty, minimums.allSatisfy({ minimum in
            minimum.map { FileSystemUtils.compareVersionComponents($0, host.systemVersion) != .orderedDescending } ?? false
        }) else { return false }
        guard let program = copy.mainExecutablePath else { return false }
        return MachOArchitectures.executableSlices(atPath: program).contains(where: host.canRun)
    }

    /// Gatekeeper may still block a downloaded app the user has not approved (flag 0x40); unreadable counts as blocked.
    private static func awaitsApproval(_ path: String) -> Bool {
        var buffer = [UInt8](repeating: 0, count: quarantineBufferSize)
        let count = getxattr(path, "com.apple.quarantine", &buffer, quarantineBufferSize, 0, 0)
        guard count >= 0 else { return errno != ENOATTR }
        let flags = String(decoding: buffer[..<count], as: UTF8.self).split(separator: ";").first
            .flatMap { UInt32($0, radix: 16) }
        return flags.map { $0 & userApprovedFlag == 0 } ?? true
    }
}

/// Apple's own `codesign`, because a separate process can be stopped when a huge or stuck bundle takes too long.
struct AppSignatureCheck: Sendable {
    static let defaultTimeoutSeconds: TimeInterval = 30

    let runner: any BoundedCommandRunning
    let executable: URL

    init(
        runner: any BoundedCommandRunning = ToolCommandRunner(timeoutSeconds: AppSignatureCheck.defaultTimeoutSeconds),
        executable: URL = URL(fileURLWithPath: "/usr/bin/codesign")
    ) {
        self.runner = runner
        self.executable = executable
    }

    /// Every sealed file and nested program is there and unchanged; a timeout or failed launch is "no".
    func isIntact(_ app: URL) async -> Bool {
        await runner.run(
            executable: executable, arguments: ["--verify", "--deep", "--strict", app.path], exactEnvironment: [:]
        )?.exitCode == 0
    }
}
