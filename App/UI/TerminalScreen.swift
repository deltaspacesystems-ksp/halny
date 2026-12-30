import SwiftUI

struct TerminalScreen: View {
    @State private var selected = 0
    @State private var pinchStart: Double?
    @State private var confirmForce = false
    private let vm = VMController.shared
    private let settings = AppSettings.shared

    private var session: TerminalSession? { vm.sessions.first { $0.id == selected } }

    var body: some View {
        ZStack {
            settings.theme.backgroundColor.ignoresSafeArea()
            if let session {
                TerminalHost(session: session, theme: settings.theme, fontSize: settings.fontSize)
                    .padding(.horizontal, 6)
                    .simultaneousGesture(pinch)
            }
            overlay
        }
        .safeAreaInset(edge: .top, spacing: 4) { header }
        .environment(\.colorScheme, settings.theme.isLight ? .light : .dark)
        .confirmationDialog("Wymusić wyłączenie?", isPresented: $confirmForce, titleVisibility: .visible) {
            Button("Wyłącz natychmiast", role: .destructive) { vm.forceOff() }
        } message: {
            Text("Niezapisane dane w maszynie przepadną.")
        }
        .onChange(of: vm.agentReady) { _, ready in
            if ready && selected == VMController.consoleCount { withAnimation { selected = 0 } }
        }
        .onChange(of: vm.phase) { _, phase in
            if phase == .starting && !vm.agentReady { selected = VMController.consoleCount }
        }
    }

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                StatusPill(phase: vm.phase, cpu: vm.stats.cpu, ready: vm.agentReady)
                    .glassEffect(.regular, in: .capsule)
                Spacer(minLength: 0)
                if !vm.sessions.isEmpty {
                    HStack(spacing: 0) { ForEach(vm.sessions) { tab($0) } }
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                PowerMenu(confirmForce: $confirmForce)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 12)
        }
    }

    private func tab(_ item: TerminalSession) -> some View {
        let isBoot = item.id == VMController.consoleCount
        return Button {
            withAnimation(.snappy) { selected = item.id }
        } label: {
            Group {
                if isBoot { Image(systemName: "power.dotted") } else { Text("\(item.id + 1)") }
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .frame(width: 34, height: 40)
            .background {
                if item.id == selected { Capsule().fill(settings.theme.accentColor.opacity(0.35)).padding(3) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isBoot ? "Konsola rozruchu" : "Konsola \(item.id + 1)")
        .accessibilityAddTraits(item.id == selected ? .isSelected : [])
    }

    @ViewBuilder private var overlay: some View {
        switch vm.phase {
        case .stopped:
            StateCard(symbol: "mountain.2.fill", title: "Alpine Linux",
                      message: vm.hasSavedState ? "Wróć tam, gdzie skończyłeś." : "Maszyna jest wyłączona.",
                      button: vm.hasSavedState ? "Wznów" : "Uruchom") { vm.start() }
        case .paused:
            StateCard(symbol: "pause.fill", title: "Wstrzymana", message: "Maszyna czeka w pamięci.", button: "Wznów") { vm.resume() }
        case .saving:
            StateCard(symbol: "internaldrive", title: "Zapisuję stan…", message: "To zajmie chwilę.", button: nil) {}
        case .failed(let message):
            StateCard(symbol: "exclamationmark.triangle.fill", title: "Maszyna się zatrzymała",
                      message: message + "\n\nZamknij i ponownie otwórz aplikację, aby spróbować jeszcze raz.", button: nil) {}
        default: EmptyView()
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? settings.fontSize
                pinchStart = start
                let size = min(max((start * value.magnification).rounded(), 8), 28)
                if size != settings.fontSize { settings.fontSize = size }
            }
            .onEnded { _ in pinchStart = nil }
    }
}

struct StatusPill: View {
    let phase: VMPhase
    let cpu: Int
    let ready: Bool

    private var info: (String, Color) {
        switch phase {
        case .needsJIT: ("Brak JIT", .orange)
        case .stopped: ("Wyłączona", .gray)
        case .starting: ("Start…", .yellow)
        case .running: ready ? ("CPU \(cpu)%", .green) : ("Rozruch…", .yellow)
        case .paused: ("Pauza", .orange)
        case .saving: ("Zapis…", .yellow)
        case .failed: ("Błąd", .red)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(info.1).frame(width: 8, height: 8)
            Text(info.0).font(.subheadline.weight(.medium)).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .accessibilityElement(children: .combine)
    }
}

struct PowerMenu: View {
    @Binding var confirmForce: Bool
    private let vm = VMController.shared

    init(confirmForce: Binding<Bool>) { _confirmForce = confirmForce }

    var body: some View {
        Menu {
            switch vm.phase {
            case .running:
                Button("Wstrzymaj", systemImage: "pause") { vm.pause() }
                Button("Uruchom ponownie", systemImage: "arrow.clockwise") { vm.reboot() }
                Button("Wyłącz", systemImage: "power") { vm.powerOff() }
                Button("Wymuś wyłączenie", systemImage: "bolt.slash", role: .destructive) { confirmForce = true }
            case .paused:
                Button("Wznów", systemImage: "play") { vm.resume() }
                Button("Wymuś wyłączenie", systemImage: "bolt.slash", role: .destructive) { confirmForce = true }
            default:
                Button("Uruchom", systemImage: "play") { vm.start() }.disabled(vm.phase != .stopped)
            }
        } label: {
            Image(systemName: "power").font(.body.weight(.semibold)).frame(width: 40, height: 40).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zasilanie")
    }
}

struct StateCard: View {
    let symbol: String
    let title: String
    let message: String
    let button: String?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(.cyan.gradient).accessibilityHidden(true)
            Text(title).font(.title2.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
            if let button {
                Button(action: action) { Text(button).font(.headline).frame(maxWidth: 180, minHeight: 32) }
                    .buttonStyle(.glassProminent).tint(.cyan)
            }
        }
        .padding(28)
        .frame(maxWidth: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
        .padding()
    }
}
