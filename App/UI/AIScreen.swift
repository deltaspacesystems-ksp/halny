import SwiftUI

@MainActor
@Observable
final class ChatModel {
    static let shared = ChatModel()
    var messages: [ChatMessage] = []
    var draft = ""
    private(set) var speed: Double?
    private(set) var task: Task<Void, Never>?

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, task == nil, let model = ModelStore.shared.selected else { return }
        draft = ""
        messages.append(ChatMessage(role: "user", content: text))
        let history = messages
        messages.append(ChatMessage(role: "assistant", content: ""))
        let index = messages.count - 1
        task = Task {
            var pieces = 0
            var first: Date?
            do {
                for try await part in LlamaEngine.shared.generate(path: model.file.path, messages: history) {
                    if first == nil { first = .now }
                    pieces += 1
                    messages[index].content += part
                    if let first, pieces > 5 { speed = Double(pieces - 1) / Date.now.timeIntervalSince(first) }
                }
            } catch {
                messages[index].content += (messages[index].content.isEmpty ? "" : "\n\n") + "⚠️ " + error.localizedDescription
            }
            if messages[index].content.isEmpty { messages.remove(at: index) }
            task = nil
        }
    }

    func stop() { task?.cancel() }
    func clear() {
        guard task == nil else { return }
        messages = []
        speed = nil
    }
}

struct AIScreen: View {
    @Bindable private var chat = ChatModel.shared
    @State private var showModels = false
    private let store = ModelStore.shared

    var body: some View {
        NavigationStack {
            Group {
                if store.selected == nil { ModelList() } else { conversation }
            }
            .navigationTitle(store.selected?.name ?? "Model AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.selected != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Wyczyść rozmowę", systemImage: "square.and.pencil") { chat.clear() }
                            .disabled(chat.messages.isEmpty || chat.task != nil)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Modele", systemImage: "cpu") { showModels = true }
                    }
                }
            }
            .sheet(isPresented: $showModels) {
                NavigationStack {
                    ModelList().navigationTitle("Modele").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gotowe") { showModels = false } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if chat.messages.isEmpty {
                    ContentUnavailableView {
                        Label("Lokalny model na GPU", systemImage: "sparkles")
                    } description: {
                        Text("Pisz tutaj albo w terminalu:\n`ai \"wyjaśnij ten błąd\"`\n`dmesg | ai \"co tu się dzieje?\"`")
                    }
                    .padding(.top, 60)
                }
                ForEach(chat.messages) { Bubble(message: $0) }
            }
            .padding()
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { composer }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let speed = chat.speed {
                Text("\(speed, format: .number.precision(.fractionLength(1))) tok./s").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Wiadomość", text: $chat.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                Button {
                    if chat.task == nil { chat.send() } else { chat.stop() }
                } label: {
                    Image(systemName: chat.task == nil ? "arrow.up" : "stop.fill").font(.headline).frame(width: 28, height: 32)
                }
                .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.cyan)
                .disabled(chat.task == nil && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(chat.task == nil ? "Wyślij" : "Zatrzymaj")
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
    }
}

private struct Bubble: View {
    let message: ChatMessage
    private var mine: Bool { message.role == "user" }
    private var text: AttributedString {
        (try? AttributedString(markdown: message.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.content)
    }

    var body: some View {
        Group {
            if message.content.isEmpty { ProgressView() } else { Text(text).textSelection(.enabled) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(mine ? Color.cyan.opacity(0.25) : Color.gray.opacity(0.18), in: .rect(cornerRadius: 20))
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, 36)
    }
}

struct ModelList: View {
    private let store = ModelStore.shared
    private let settings = AppSettings.shared

    var body: some View {
        List {
            Section {
                ForEach(ModelInfo.catalog) { row($0) }
            } footer: {
                Text("Model działa w całości na telefonie. Po pobraniu nie potrzebuje internetu.")
            }
        }
        .alert("Pobieranie modelu", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") {}
        } message: { Text(store.error ?? "") }
    }

    private func row(_ model: ModelInfo) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name).font(.headline)
                Text("\(model.detail) · \(model.size.formatted(.byteCount(style: .file)))").font(.caption).foregroundStyle(.secondary)
                if let progress = store.progress[model.id] { ProgressView(value: progress).tint(.cyan) }
            }
            Spacer()
            if store.progress[model.id] != nil {
                Button("Anuluj", systemImage: "xmark") { store.cancel(model) }.labelStyle(.iconOnly).buttonStyle(.glass)
            } else if store.installed.contains(model.id) {
                if settings.modelID == model.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.cyan).font(.title3).accessibilityLabel("Wybrany")
                } else {
                    Button("Użyj") { settings.modelID = model.id }.buttonStyle(.glass)
                }
            } else {
                Button("Pobierz") { store.download(model) }.buttonStyle(.glassProminent).tint(.cyan)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            if store.installed.contains(model.id) { Button("Usuń", role: .destructive) { store.delete(model) } }
        }
    }
}
