import Foundation
import Security

/// Minimal ntfy client: publish with buttons, and poll a reply topic.
/// Docs: https://docs.ntfy.sh/publish/ (JSON publishing, "http" actions) and /subscribe/api/ (poll=1).
public struct NtfyClient {
    public struct Action: Codable, Equatable {
        public var action = "http"
        public var label: String
        public var url: String
        public var method = "POST"
        public var body: String
        public var clear = true
        public init(label: String, url: String, body: String) { self.label = label; self.url = url; self.body = body }
    }
    public struct Message: Codable, Equatable {
        public var topic: String
        public var title: String
        public var message: String
        public var priority: Int
        public var tags: [String]
        public var actions: [Action]?
        /// Same sequence ID = the phone replaces the earlier alert instead of adding a new one.
        public var sequence_id: String?
        public init(topic: String, title: String, message: String, priority: Int, tags: [String], actions: [Action]? = nil,
                    sequenceID: String? = nil) {
            self.topic = topic; self.title = title; self.message = message
            self.priority = priority; self.tags = tags; self.actions = actions; self.sequence_id = sequenceID
        }
    }
    public struct Received: Codable, Sendable {
        public var id: String; public var time: Int; public var event: String
        public var topic: String?; public var title: String?; public var message: String?
    }

    public var server: URL
    public init(server: URL) { self.server = server }

    /// Synchronous publish with a short timeout. Returns false on any failure.
    @discardableResult
    public func publish(_ m: Message, timeout: TimeInterval = 10) -> Bool {
        var req = URLRequest(url: server, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(m)
        return Self.syncStatus(req, timeout: timeout).map { (200..<300).contains($0.0) } ?? false
    }

    /// Fetches messages on `topic` newer than `since` (unix seconds) without holding a connection open.
    public func poll(topic: String, since: Int, timeout: TimeInterval = 10) -> [Received] {
        guard var comps = URLComponents(url: server.appendingPathComponent(topic).appendingPathComponent("json"),
                                        resolvingAgainstBaseURL: false) else { return [] }
        comps.queryItems = [URLQueryItem(name: "poll", value: "1"), URLQueryItem(name: "since", value: String(since))]
        guard let url = comps.url else { return [] }
        guard let (_, data) = Self.syncStatus(URLRequest(url: url, timeoutInterval: timeout), timeout: timeout) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONDecoder().decode(Received.self, from: Data($0.utf8))
        }.filter { $0.event == "message" }
    }

    private static func syncStatus(_ req: URLRequest, timeout: TimeInterval) -> (Int, Data)? {
        let sem = DispatchSemaphore(value: 0)
        var result: (Int, Data)?
        let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse { result = (http.statusCode, data ?? Data()) }
            sem.signal()
        }
        task.resume()
        if sem.wait(timeout: .now() + timeout + 1) == .timedOut { task.cancel(); return nil }
        return result
    }

    /// A long random topic name. Anyone who knows it can read or post, so it acts like a password.
    public static func randomTopic(prefix: String = "clamped") -> String {
        var bytes = [UInt8](repeating: 0, count: 18)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return prefix + "-" + bytes.map { String(format: "%02x", $0) }.joined()
    }
}
