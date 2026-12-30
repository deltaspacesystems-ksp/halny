import Foundation

/// Klient QMP. Cały stan żyje na głównej kolejce.
@MainActor
final class QMPClient {
    private let channel: Channel
    private var splitter = LineSplitter()
    private var pending: [Int: CheckedContinuation<Any, Error>] = [:]
    private var nextID = 1
    var onEvent: ((String, [String: Any]) -> Void)?

    init(channel: Channel) {
        self.channel = channel
        channel.onData(queue: .main) { [weak self] data in
            MainActor.assumeIsolated { self?.receive(data) }
        }
        channel.send("{\"execute\":\"qmp_capabilities\"}\n")
    }

    @discardableResult
    func execute(_ command: String, _ arguments: [String: Any] = [:]) async throws -> Any {
        let id = nextID
        nextID += 1
        let data = try JSONSerialization.data(withJSONObject: ["execute": command, "arguments": arguments, "id": id])
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            channel.send(Array(data) + [10])
        }
    }

    /// Pole "status" z query-status albo query-migrate.
    func status(_ command: String) async throws -> String {
        (try await execute(command) as? [String: Any])?["status"] as? String ?? ""
    }

    /// Polecenie monitora HMP. Każdy tekst w odpowiedzi oznacza błąd (hostfwd_add).
    func monitor(_ line: String) async throws {
        let reply = try await execute("human-monitor-command", ["command-line": line]) as? String ?? ""
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { throw HalnyError(text) }
    }

    func failAll(_ error: Error) {
        let all = pending.values
        pending.removeAll()
        all.forEach { $0.resume(throwing: error) }
    }

    private func receive(_ data: ArraySlice<UInt8>) {
        for line in splitter.push(data) {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let event = json["event"] as? String {
                onEvent?(event, json["data"] as? [String: Any] ?? [:])
            } else if let id = json["id"] as? Int, let continuation = pending.removeValue(forKey: id) {
                if let error = json["error"] as? [String: Any] {
                    continuation.resume(throwing: HalnyError(error["desc"] as? String ?? "Błąd QMP"))
                } else {
                    continuation.resume(returning: json["return"] ?? [:])
                }
            }
        }
    }
}
