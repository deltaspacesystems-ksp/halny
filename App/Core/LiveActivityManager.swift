import ActivityKit
import Foundation

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var activity: Activity<HalnyActivityAttributes>?
    private var lastUpdate = Date.distantPast
    private var lastRunning: Bool?

    /// Usuwa aktywności pozostawione przez poprzedni proces.
    func cleanUp() {
        for old in Activity<HalnyActivityAttributes>.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func update() {
        let vm = VMController.shared
        guard AppSettings.shared.liveActivity, let startedAt = vm.startedAt else { return end() }
        let running = vm.phase == .running
        guard running != lastRunning || Date.now.timeIntervalSince(lastUpdate) > 5 else { return }
        lastRunning = running
        lastUpdate = .now
        let state = HalnyActivityAttributes.ContentState(
            isRunning: running, cpu: vm.stats.cpu, memoryUsedMB: vm.stats.memoryUsedKB / 1024,
            memoryTotalMB: vm.stats.memoryTotalKB / 1024, startedAt: startedAt, history: Array(vm.cpuHistory.suffix(20)))
        // Bez świeżych danych system oznaczy aktywność jako nieaktualną.
        let content = ActivityContent(state: state, staleDate: .now + 60)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: HalnyActivityAttributes(name: "Alpine Linux"), content: content)
        }
    }

    func end() {
        lastRunning = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
