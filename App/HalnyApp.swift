import SwiftUI

@main
struct HalnyApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        TogglePauseIntent.handler = {
            let vm = VMController.shared
            if vm.phase == .running { vm.pause() } else { vm.resume() }
        }
        LiveActivityManager.shared.cleanUp()
    }

    var body: some Scene {
        WindowGroup { RootView() }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    LlamaEngine.shared.isForeground = true
                    AIServer.shared.start()
                    KeepAlive.shared.set(false)
                    VMController.shared.enterForeground()
                case .background:
                    LlamaEngine.shared.isForeground = false
                    if AppSettings.shared.keepAlive, VMController.shared.phase == .running { KeepAlive.shared.set(true) }
                    VMController.shared.enterBackground()
                default:
                    VMController.shared.prepareForBackground()
                }
            }
    }
}

struct RootView: View {
    enum Screen: String { case terminal, ai, system, settings }
    @State private var screen = Screen(rawValue: ProcessInfo.processInfo.environment["HALNY_TAB"] ?? "") ?? .terminal
    private let vm = VMController.shared

    var body: some View {
        TabView(selection: $screen) {
            Tab("Terminal", systemImage: "terminal", value: .terminal) { TerminalScreen() }
            Tab("AI", systemImage: "sparkles", value: .ai) { AIScreen() }
            Tab("System", systemImage: "gauge.with.dots.needle.50percent", value: .system) { SystemScreen() }
            Tab("Ustawienia", systemImage: "gearshape", value: .settings) { SettingsScreen() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(.cyan)
        .fullScreenCover(isPresented: .constant(vm.phase == .needsJIT)) { JITScreen() }
        .alert("Halny", isPresented: Binding(get: { vm.notice != nil }, set: { if !$0 { vm.notice = nil } })) {
            Button("OK") {}
        } message: { Text(vm.notice ?? "") }
        .onChange(of: vm.phase) { _, phase in
            Autotest.shared.log("phase \(phase)")
            LiveActivityManager.shared.update()
        }
    }
}
