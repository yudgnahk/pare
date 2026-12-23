import Foundation
@testable import PareCore

/// Small `.app` bundles for tests, always inside a folder the test created.
enum AppBundleFixture {
    struct Info {
        var id: String? = "com.example.myapp"
        var short: String?
        var build: String?
        var hasExecutable = true
        var minimumSystem: String? = "13.0"
        /// `cputype` and `cpusubtype` of the main program.
        var cpu: (type: UInt32, subtype: UInt32) = (0x0100_000C, 0)

        init(id: String? = "com.example.myapp", short: String?, build: String?, hasExecutable: Bool = true) {
            self.id = id
            self.short = short
            self.build = build
            self.hasExecutable = hasExecutable
        }

        /// The usual case: both version keys hold the same number.
        init(id: String? = "com.example.myapp", build: String, hasExecutable: Bool = true, minimumSystem: String? = "13.0") {
            self.init(id: id, short: build, build: build, hasExecutable: hasExecutable)
            self.minimumSystem = minimumSystem
        }
    }

    @discardableResult
    static func make(in folder: URL, name: String, version: String) throws -> URL {
        try make(in: folder, name: name, info: Info(build: version))
    }

    @discardableResult
    static func make(in folder: URL, name: String, info: Info) throws -> URL {
        let app = folder.appending(path: "\(name).app")
        let programs = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        var plist: [String: Any] = ["CFBundleExecutable": "tool"]
        plist["CFBundleIdentifier"] = info.id
        plist["CFBundleShortVersionString"] = info.short
        plist["CFBundleVersion"] = info.build
        plist["LSMinimumSystemVersion"] = info.minimumSystem
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        if info.hasExecutable {
            let program = programs.appending(path: "tool")
            try MachOFixture.header(fileType: 2, cpuType: info.cpu.type, cpuSubtype: info.cpu.subtype).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        return URL(fileURLWithPath: app.path)
    }
}

extension NewerAppCopyCheck {
    /// An Apple silicon Mac on macOS 15.1 that never runs `codesign`.
    static func fixture(
        cpu: HostRuntime.CPU? = .appleSilicon,
        hasRosetta: Bool = false,
        isSignatureIntact: @escaping @Sendable (URL) async -> Bool = { _ in true }
    ) -> NewerAppCopyCheck {
        NewerAppCopyCheck(
            host: HostRuntime(systemVersion: [15, 1, 0], cpu: cpu, hasRosetta: hasRosetta), isSignatureIntact: isSignatureIntact)
    }
}
