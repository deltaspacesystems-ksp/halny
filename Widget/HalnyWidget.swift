import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct HalnyWidgets: WidgetBundle {
    var body: some Widget { HalnyLiveActivity() }
}

struct HalnyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HalnyActivityAttributes.self) { context in
            LockScreenView(state: context.state, name: context.attributes.name, stale: context.isStale)
                .activityBackgroundTint(.black.opacity(0.55))
                .activitySystemActionForegroundColor(.cyan)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.name, systemImage: "mountain.2.fill")
                        .font(.headline).foregroundStyle(.cyan)
                }
                DynamicIslandExpandedRegion(.trailing) { Uptime(state: context.state, stale: context.isStale) }
                DynamicIslandExpandedRegion(.bottom) { Metrics(state: context.state) }
            } compactLeading: {
                Image(systemName: context.state.isRunning ? "mountain.2.fill" : "pause.fill").foregroundStyle(.cyan)
            } compactTrailing: {
                Text("\(context.state.cpu)%").monospacedDigit().foregroundStyle(.cyan)
            } minimal: {
                Gauge(value: Double(context.state.cpu), in: 0...100) { Image(systemName: "mountain.2.fill") }
                    .gaugeStyle(.accessoryCircularCapacity).tint(.cyan)
            }
            .keylineTint(.cyan)
        }
    }
}

private struct Uptime: View {
    let state: HalnyActivityAttributes.ContentState
    let stale: Bool
    var body: some View {
        if stale {
            Text("uśpiona").font(.subheadline).foregroundStyle(.secondary)
        } else if state.isRunning {
            Text(state.startedAt, style: .timer)
                .font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing).frame(maxWidth: 80)
        } else {
            Text("wstrzymana").font(.subheadline).foregroundStyle(.orange)
        }
    }
}

private struct Metrics: View {
    let state: HalnyActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                bar("CPU", "\(state.cpu)%", Double(state.cpu) / 100)
                bar("RAM", "\(state.memoryUsedMB) MB", Double(state.memoryUsedMB) / Double(max(1, state.memoryTotalMB)))
            }
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(state.history.enumerated()), id: \.offset) { _, value in
                    Capsule().fill(.cyan.gradient).frame(width: 3, height: 4 + CGFloat(min(value, 100)) * 0.3)
                }
            }
            .frame(width: 100, height: 34, alignment: .bottomTrailing)
            .accessibilityHidden(true)
            Button(intent: TogglePauseIntent()) {
                Image(systemName: state.isRunning ? "pause.fill" : "play.fill").frame(width: 20, height: 24)
            }
            .tint(.cyan)
            .accessibilityLabel(state.isRunning ? "Wstrzymaj" : "Wznów")
        }
    }

    private func bar(_ title: String, _ value: String, _ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }.font(.caption2)
            ProgressView(value: min(max(fraction, 0), 1)).tint(.cyan)
        }
    }
}

private struct LockScreenView: View {
    let state: HalnyActivityAttributes.ContentState
    let name: String
    let stale: Bool
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label(name, systemImage: "mountain.2.fill").font(.headline).foregroundStyle(.cyan)
                Spacer()
                Uptime(state: state, stale: stale)
            }
            Metrics(state: state)
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}
