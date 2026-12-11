import Foundation
import ClampedCore
import ClampedSystem

/// `clamped hook`: called by Claude Code for every hook event, with the event JSON on stdin.
/// Golden rule: never block or break the agent. If anything goes wrong, exit 0 and print nothing.
enum HookCommand {
    static func run() -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard !input.isEmpty, input.count < 4 << 20 else { return 0 }
        // Permission requests may wait for a phone answer; everything else must be quick.
        let isPermission = (try? HookEvent.parse(input))?.kind == .permissionRequest
        let timeout: TimeInterval = isPermission ? 880 : 2
        let req = DaemonRequest(op: .hook, payload: String(decoding: input, as: UTF8.self))
        guard let body = try? JSONEncoder().encode(req),
              let replyData = try? UnixSocketClient.send(body, to: Paths.socket, timeout: timeout),
              let reply = try? JSONDecoder().decode(DaemonResponse.self, from: replyData) else { return 0 }
        if let out = reply.hookOutput { FileHandle.standardOutput.write(Data((out + "\n").utf8)) }
        return 0
    }
}
