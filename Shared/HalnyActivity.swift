import ActivityKit
import AppIntents
import Foundation

struct HalnyActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isRunning: Bool
        var cpu: Int
        var memoryUsedMB: Int
        var memoryTotalMB: Int
        var startedAt: Date
        var history: [Int]
    }
    var name: String
}

/// Przycisk na Live Activity. iOS wykonuje go w procesie aplikacji.
struct TogglePauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wstrzymaj lub wznów Halnego"
    static let isDiscoverable = false
    @MainActor static var handler: (() -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.handler?()
        return .result()
    }
}
