import SwiftUI

struct SystemScreen: View {
    private let vm = VMController.shared
    @State private var confirmForce = false

    var body: some View {
        NavigationStack {
            ScrollView {
                GlassEffectContainer(spacing: 14) {
                    VStack(spacing: 14) {
                        machine
                        processor
                        HStack(spacing: 14) {
                            Meter(title: "Pamięć", used: vm.stats.memoryUsedKB, total: vm.stats.memoryTotalKB)
                            Meter(title: "Dysk", used: vm.stats.diskUsedKB, total: vm.stats.diskTotalKB)
                        }
                        details
                    }
                    .padding()
                }
            }
            .background(LinearGradient(colors: [.cyan.opacity(0.22), .indigo.opacity(0.18), .clear],
                                       startPoint: .topLeading, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("System")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { PowerMenu(confirmForce: $confirmForce) } }
            .confirmationDialog("Wymusić wyłączenie?", isPresented: $confirmForce, titleVisibility: .visible) {
                Button("Wyłącz natychmiast", role: .destructive) { vm.forceOff() }
            }
        }
    }

    private var machine: some View {
        HStack(spacing: 14) {
            Image(systemName: "mountain.2.fill").font(.largeTitle).foregroundStyle(.cyan.gradient)
            VStack(alignment: .leading, spacing: 2) {
                Text("Alpine Linux").font(.title3.bold())
                Text(vm.guestVersion ?? "aarch64 · UEFI · Limine · btrfs").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(phase: vm.phase, cpu: vm.stats.cpu, ready: vm.agentReady)
        }
        .card()
    }

    private var processor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Procesor").font(.headline)
                Spacer()
                Text("\(vm.stats.cpu)%").monospacedDigit().foregroundStyle(.secondary)
            }
            Sparkline(values: vm.cpuHistory).frame(height: 70)
                .accessibilityLabel("Obciążenie procesora \(vm.stats.cpu) procent")
            Text("Obciążenie \(vm.stats.load)").font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var details: some View {
        VStack(spacing: 10) {
            if let startedAt = vm.startedAt {
                LabeledContent("Czas pracy") { Text(startedAt, style: .timer).monospacedDigit() }
            }
            LabeledContent("Pamięć aplikacji", value: Int64(halny_footprint()).formatted(.byteCount(style: .memory)))
            LabeledContent("Dysk na telefonie", value: VMFiles.diskBytes.formatted(.byteCount(style: .file)))
        }
        .font(.subheadline)
        .card()
    }
}

private extension View {
    func card() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}

private struct Meter: View {
    let title: String
    let used: Int, total: Int
    private var fraction: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
    private func size(_ kb: Int) -> String { (Int64(kb) * 1024).formatted(.byteCount(style: .memory)) }

    var body: some View {
        VStack(spacing: 8) {
            Gauge(value: fraction) { EmptyView() } currentValueLabel: {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
            }
            .gaugeStyle(.accessoryCircularCapacity).tint(.cyan).scaleEffect(1.25).padding(8)
            Text(title).font(.headline)
            Text("\(size(used)) z \(size(total))").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .card()
    }
}

private struct Sparkline: View {
    let values: [Int]
    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / 39
            let start = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: start + step * CGFloat(i), y: size.height - 2 - (size.height - 4) * CGFloat(min(v, 100)) / 100)
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: start, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [.cyan.opacity(0.45), .clear]), startPoint: .zero,
                                                     endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(.cyan), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
    }
}
