import Foundation
import ClampedSafety

/// Talks to the root helper. If the helper is missing, every call returns nil.
public enum HelperClient {
    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: "/Library/PrivilegedHelperTools/\(HelperConstants.label)") }

    public static func send(_ r: HelperRequest) -> HelperResponse? {
        guard FileManager.default.fileExists(atPath: HelperConstants.socketPath),
              let body = try? JSONEncoder().encode(r),
              let reply = try? UnixSocketClient.send(body, to: HelperConstants.socketPath, timeout: 3) else { return nil }
        return try? JSONDecoder().decode(HelperResponse.self, from: reply)
    }
}
