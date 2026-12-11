import Foundation

/// One long-lived connection to ntfy that delivers new messages on several topics as they arrive.
/// Uses a single request instead of polling (ntfy.sh allows ~1 request / 5 s per user).
/// Reconnects on its own with growing waits (2 s → 60 s, plus jitter) and asks for what it missed.
public final class NtfyStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let server: URL
    private let topics: [String]
    private let onMessage: @Sendable (NtfyClient.Received) -> Void
    private let queue = DispatchQueue(label: "clamped.ntfy.stream")
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()
    private var since: String
    private var backoff: Double = 2
    private var stopped = false

    public init(server: URL, topics: [String], onMessage: @escaping @Sendable (NtfyClient.Received) -> Void) {
        self.server = server
        self.topics = topics
        self.onMessage = onMessage
        self.since = String(Int(Date().timeIntervalSince1970))   // only new messages
    }

    public func start() { queue.async { self.connect() } }

    public func stop() {
        queue.async {
            self.stopped = true
            self.task?.cancel()
            self.session?.invalidateAndCancel()
        }
    }

    private func connect() {
        guard !stopped else { return }
        var comps = URLComponents(url: server.appendingPathComponent(topics.joined(separator: ",")).appendingPathComponent("json"),
                                  resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "since", value: since)]
        guard let url = comps?.url else { return }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120        // ntfy sends a keepalive every ~45 s
        cfg.timeoutIntervalForResource = 60 * 60 * 24 * 7
        let oq = OperationQueue(); oq.underlyingQueue = queue; oq.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: oq)
        buffer.removeAll()
        task = session?.dataTask(with: url)
        task?.resume()
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let m = try? JSONDecoder().decode(NtfyClient.Received.self, from: Data(line)) else { continue }
            backoff = 2                                     // connection is healthy
            if m.event == "message" {
                since = m.id                                // on reconnect, resume right after this one
                onMessage(m)
            }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        guard !stopped else { return }
        let wait = backoff + Double.random(in: 0...1)
        backoff = min(backoff * 2, 60)
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in self?.connect() }
    }
}
