import Observation
import SwiftTerm
import SwiftUI
import UIKit

@MainActor
@Observable
final class KeyBarModel {
    @ObservationIgnored weak var view: TerminalView?
    @ObservationIgnored var host: UIViewController?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    var control = false { didSet { if view?.controlModifier != control { view?.controlModifier = control } } }
    var alt = false { didSet { if view?.metaModifier != alt { view?.metaModifier = alt } } }

    init(view: TerminalView) {
        self.view = view
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .terminalViewControlModifierReset, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.control = false }
            },
            center.addObserver(forName: .terminalViewMetaModifierReset, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.alt = false }
            },
        ]
    }

    func arrow(_ letter: Character) {
        guard let view else { return }
        if control || alt {
            view.send(txt: "\u{1b}[1;\(control && alt ? 7 : control ? 5 : 3)\(letter)")
            control = false
            alt = false
        } else {
            view.send(txt: (view.getTerminal().applicationCursor ? "\u{1b}O" : "\u{1b}[") + String(letter))
        }
    }

    func key(_ text: String) { view?.insertText(text) }
    func raw(_ text: String) { view?.send(txt: text) }

    func paste() {
        guard let view, let text = UIPasteboard.general.string else { return }
        let bracketed = view.getTerminal().bracketedPasteMode
        // Tekst nie może sam zakończyć trybu wklejania.
        let clean = text.replacingOccurrences(of: "\u{1b}", with: "").replacingOccurrences(of: "\n", with: "\r")
        view.send(txt: bracketed ? "\u{1b}[200~\(clean)\u{1b}[201~" : clean)
    }

    func hideKeyboard() { _ = view?.resignFirstResponder() }
}

struct KeyBar: View {
    let model: KeyBarModel

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    KeyButton("esc") { model.raw("\u{1b}") }
                    KeyButton("ctrl", active: model.control) { model.control.toggle() }
                    KeyButton("alt", active: model.alt) { model.alt.toggle() }
                    KeyButton("tab") { model.raw("\t") }
                    KeyButton(symbol: "arrow.left", label: "W lewo", repeats: true) { model.arrow("D") }
                    KeyButton(symbol: "arrow.up", label: "W górę", repeats: true) { model.arrow("A") }
                    KeyButton(symbol: "arrow.down", label: "W dół", repeats: true) { model.arrow("B") }
                    KeyButton(symbol: "arrow.right", label: "W prawo", repeats: true) { model.arrow("C") }
                    ForEach(["|", "/", "-", "~", "$", "&", ">", "*", "\"", "'"], id: \.self) { key in
                        KeyButton(key) { model.key(key) }
                    }
                    Group {
                        KeyButton("home") { model.raw("\u{1b}[H") }
                        KeyButton("end") { model.raw("\u{1b}[F") }
                        KeyButton("pg↑") { model.raw("\u{1b}[5~") }
                        KeyButton("pg↓") { model.raw("\u{1b}[6~") }
                        KeyButton(symbol: "doc.on.clipboard", label: "Wklej") { model.paste() }
                        KeyButton(symbol: "keyboard.chevron.compact.down", label: "Ukryj klawiaturę") { model.hideKeyboard() }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }
        .scrollIndicators(.hidden)
    }
}

private struct KeyButton: View {
    var text: String?
    var symbol: String?
    var label: String
    var active = false
    var repeats = false
    let action: () -> Void

    init(_ text: String, active: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.label = text
        self.active = active
        self.action = action
    }

    init(symbol: String, label: String, repeats: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.repeats = repeats
        self.action = action
    }

    var body: some View {
        Button {
            UIDevice.current.playInputClick()
            action()
        } label: {
            Group {
                if let symbol { Image(systemName: symbol) } else { Text(text ?? "") }
            }
            .font(.system(size: 15, weight: .medium, design: .monospaced))
            .foregroundStyle(active ? SwiftUI.Color.black : SwiftUI.Color.primary)
            .frame(minWidth: 26, minHeight: 40)
            .padding(.horizontal, 8)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .glassEffect(active ? .regular.tint(.cyan).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
