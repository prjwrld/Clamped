import Foundation

public enum Shell {
    /// Runs a program directly (no shell, so no quoting problems) and returns exit code + output.
    @discardableResult
    public static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

public enum Pmset {
    /// Reads `SleepDisabled` from `pmset -g`.
    public static func sleepDisabled() -> Bool {
        let out = Shell.run("/usr/bin/pmset", ["-g"]).output
        for line in out.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.first == "SleepDisabled", let v = parts.last { return v == "1" }
        }
        return false
    }
    /// Needs root.
    @discardableResult
    public static func setSleepDisabled(_ on: Bool) -> Bool {
        Shell.run("/usr/bin/pmset", ["-a", "disablesleep", on ? "1" : "0"]).status == 0
    }
    @discardableResult
    public static func sleepNow() -> Bool { Shell.run("/usr/bin/pmset", ["sleepnow"]).status == 0 }
}
