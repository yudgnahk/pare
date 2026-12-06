import Foundation

/// Builds `paseo://h/<serverId>/agent/<agentId>`, the link Paseo's desktop app opens an agent from.
public enum PaseoDeepLink {
    public static let appBundleIdentifier = "sh.paseo.desktop"
    static let maxServerIDFileBytes = 256

    public static var defaultServerIDFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".paseo/server-id")
    }

    public static func agentURL(serverID: String, agentID: UUID) -> URL? {
        guard isValidServerID(serverID) else { return nil }
        return URL(string: "paseo://h/\(serverID)/agent/\(agentID.uuidString.lowercased())")
    }

    /// The daemon's id from `~/.paseo/server-id`; nil unless it is a small regular file holding one plain token.
    public static func readServerID(from file: URL = defaultServerIDFile) -> String? {
        // attributesOfItem does not follow symlinks, so a linked file reads as non-regular.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= maxServerIDFileBytes,
              let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        let id = text.trimmingCharacters(in: .newlines)
        return isValidServerID(id) ? id : nil
    }

    /// Letters, digits, `_` and `-` only, so the id can never add a path segment, query or fragment.
    static func isValidServerID(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || byte == 0x5F || byte == 0x2D
        }
    }
}
