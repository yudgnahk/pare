import Foundation

/// Android Virtual Device homes, in the emulator's lookup order, then `~/.android/avd`.
enum AndroidAVDRoots {
    static func resolve(environment: [String: String], home: URL) -> [URL] {
        func declared(_ key: String) -> URL? { VMDiskRoots.declaredPath(environment[key], home: home) }
        let roots: [URL?] = [
            declared("ANDROID_AVD_HOME"),
            declared("ANDROID_EMULATOR_HOME")?.appending(path: "avd"),
            declared("ANDROID_USER_HOME")?.appending(path: "avd"),
            declared("ANDROID_SDK_HOME")?.appending(path: ".android/avd"),
            home.appending(path: ".android/avd"),
        ]
        return VMDiskRoots.unique(roots.compactMap { $0 }, by: { $0 })
    }
}
