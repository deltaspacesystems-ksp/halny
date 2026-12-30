import Foundation
import UIKit

/// Test end-to-end w symulatorze, sterowany z CI zmienną HALNY_AUTOTEST. Na telefonie nic nie robi.
@MainActor
final class Autotest {
    static let shared = Autotest()
    #if targetEnvironment(simulator)
    private let commands = ProcessInfo.processInfo.environment["HALNY_AUTOTEST"]
    private let file = URL.documentsDirectory.appending(path: "autotest.log")
    private var ran = false
    private var prompt = false

    func log(_ text: String) {
        guard commands != nil else { return }
        append(Data("\n@@ \(Int(Date.now.timeIntervalSince1970 * 1000) % 1_000_000) \(text)\n".utf8))
    }

    /// Pokazuje, czy iOS nie zamraża głównej kolejki po wyjściu z aplikacji.
    func heartbeat() {
        guard commands != nil else { return }
        Task {
            for i in 1...12 {
                try? await Task.sleep(for: .seconds(1))
                log("puls \(i), tło \(Int(min(UIApplication.shared.backgroundTimeRemaining, 999)))")
            }
        }
    }

    func agentReady() {
        guard let commands, !ran, let session = VMController.shared.sessions.first else { return }
        ran = true
        log("agent")
        session.tap = { [weak self] in
            self?.append(Data($0))
            if String(decoding: $0, as: UTF8.self).contains("❯") { self?.prompt = true }
        }
        Task {
            // Enter wywołuje znak zachęty także po wznowieniu zapisanego stanu.
            while !prompt {
                try? await Task.sleep(for: .seconds(2))
                session.type("\r")
            }
            try? await Task.sleep(for: .seconds(2))
            session.type(commands + "\r")
        }
    }

    private func append(_ data: Data) {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
    }
    #else
    func log(_ text: String) {}
    func heartbeat() {}
    func agentReady() {}
    #endif
}
