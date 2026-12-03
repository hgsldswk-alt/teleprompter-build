import SwiftUI
import AVKit
import GameController

struct RemoteControl: UIViewRepresentable {
    var cameraEnabled: Bool
    var keysEnabled = true
    var bindings = RemoteBindings()
    var learning = false
    var onKey: (String) -> Void
    var onCapture: () -> Void

    final class Receiver: UIView {
        var onKey: (String) -> Void = { _ in }
        var onCapture: () -> Void = {}
        var bindings = RemoteBindings()
        var learning = false
        var enabled = true
        private var gamepad: GamepadInput?
        private var midi: MIDIRemoteInput?
        override var canBecomeFirstResponder: Bool { true }
        override var keyCommands: [UIKeyCommand]? {
            (learning ? Set(RemoteBindings().keys.keys).union(bindings.keys.keys) : Set(bindings.keys.keys)).sorted()
                .filter { !$0.hasPrefix("gamepad:") && !$0.hasPrefix("midi:") }.map {
                let command = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(receive(_:)))
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
        @objc func receive(_ command: UIKeyCommand) { if enabled, let input = command.input { onKey(input) } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, enabled { becomeFirstResponder() }
            updateGamepad()
        }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if enabled, learning {
                let values = presses.compactMap(\.key).map {
                    switch $0.keyCode {
                    case .keyboardLeftArrow: return UIKeyCommand.inputLeftArrow
                    case .keyboardRightArrow: return UIKeyCommand.inputRightArrow
                    default: return $0.charactersIgnoringModifiers
                    }
                }
                if let key = values.first(where: { !$0.isEmpty && bindings.action(for: $0) == nil }) { onKey(key) }
            }
            super.pressesBegan(presses, with: event)
        }

        func updateGamepad() {
            if enabled, window != nil {
                if gamepad == nil {
                    gamepad = GamepadInput { [weak self] key in
                        guard let self, self.enabled else { return }
                        self.onKey(key)
                    }
                }
                if midi == nil && (learning || bindings.keys.keys.contains(where: { $0.hasPrefix("midi:") })) {
                    midi = MIDIRemoteInput { [weak self] key in
                        guard let self, self.enabled else { return }
                        self.onKey(key)
                    }
                }
            } else { gamepad = nil; midi = nil }
        }
        @available(iOS 17.2, *)
        func enableCapture(_ enabled: Bool) {
            if let interaction = interactions.compactMap({ $0 as? AVCaptureEventInteraction }).first { interaction.isEnabled = enabled }
            else if enabled {
                let interaction = AVCaptureEventInteraction { [weak self] event in
                    if event.phase == .ended { self?.onCapture() }
                }
                addInteraction(interaction)
            }
        }
    }
    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.onKey = onKey
        view.onCapture = onCapture
        view.bindings = bindings
        view.learning = learning
        view.enabled = keysEnabled
        if #available(iOS 17.2, *) { view.enableCapture(cameraEnabled) }
        return view
    }
    func updateUIView(_ view: Receiver, context: Context) {
        view.onKey = onKey
        view.onCapture = onCapture
        view.bindings = bindings
        view.learning = learning
        view.enabled = keysEnabled
        view.updateGamepad()
        if keysEnabled, view.window != nil, !view.isFirstResponder { view.becomeFirstResponder() }
        if !keysEnabled, view.isFirstResponder { view.resignFirstResponder() }
        if #available(iOS 17.2, *) { view.enableCapture(cameraEnabled) }
    }
    static func name(_ key: String) -> String {
        switch key {
        case UIKeyCommand.inputDownArrow: return "↓"
        case UIKeyCommand.inputUpArrow: return "↑"
        case UIKeyCommand.inputLeftArrow: return "←"
        case UIKeyCommand.inputRightArrow: return "→"
        case UIKeyCommand.inputPageDown: return "Page Down"
        case UIKeyCommand.inputPageUp: return "Page Up"
        case " ": return L("空格")
        case "\r": return L("回车")
        default:
            if key.hasPrefix("gamepad:") { return String(key.dropFirst(8)) }
            if key.hasPrefix("midi:") { return "MIDI " + String(key.dropFirst(5)) }
            return key
        }
    }
}

private final class GamepadInput {
    private var observers: [NSObjectProtocol] = []
    private var inputs: [ObjectIdentifier: [GCControllerButtonInput]] = [:]
    private let receive: (String) -> Void

    init(receive: @escaping (String) -> Void) {
        self.receive = receive
        GCController.controllers().forEach { attach($0) }
        observers = [
            NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
                if let controller = note.object as? GCController { self?.attach(controller) }
            },
            NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
                if let controller = note.object as? GCController { self?.detach(controller) }
            }
        ]
    }

    private func attach(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        let buttons = [("A", gamepad.buttonA), ("B", gamepad.buttonB), ("X", gamepad.buttonX), ("Y", gamepad.buttonY),
                       ("↑", gamepad.dpad.up), ("↓", gamepad.dpad.down), ("←", gamepad.dpad.left), ("→", gamepad.dpad.right),
                       ("L", gamepad.leftShoulder), ("R", gamepad.rightShoulder)]
        inputs[ObjectIdentifier(controller)] = buttons.map(\.1)
        for (name, button) in buttons {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { DispatchQueue.main.async { self?.receive("gamepad:" + name) } }
            }
        }
    }

    private func detach(_ controller: GCController) {
        inputs.removeValue(forKey: ObjectIdentifier(controller))?.forEach { $0.pressedChangedHandler = nil }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        inputs.values.joined().forEach { $0.pressedChangedHandler = nil }
    }
}

struct RemoteTestView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var purchases: PurchaseStore
    @State private var lastKey = ""
    @State private var chosen: RemoteAction = .next
    @State private var conflict: String?
    @State private var learning = false
    @State private var preview = false
    @State private var offer: PremiumOffer?
    @State private var showPaywall = false
    var body: some View {
        NavigationStack {
            Form {
                Label(L("按一下翻页笔或键盘"), systemImage: "keyboard").foregroundStyle(Design.amber)
                Text(lastKey.isEmpty ? L("等待按键") : lastKey).font(.title.monospaced()).accessibilityIdentifier("lastRemoteKey")
                Picker(L("遥控动作"), selection: $chosen) { ForEach(RemoteAction.allCases, id: \.self) { Text($0.title).tag($0) } }
                Button(learning ? L("取消学习") : L("学习按键")) {
                    if learning { learning = false; return }
                    PremiumOffer.request(.remote, purchases: purchases, offer: $offer, locked: { showPaywall = true }) {
                        preview = $0
                        learning = true
                    }
                }.accessibilityIdentifier("learnRemoteKey")
                if learning { Label(L("按下要绑定的按键"), systemImage: "dot.radiowaves.left.and.right") }
                ForEach(settings.remoteBindings.keys.keys.sorted(), id: \.self) { key in
                    if let action = settings.remoteBindings.action(for: key) {
                        LabeledContent(RemoteControl.name(key), value: action.title)
                            .swipeActions {
                                if purchases.hasLegacyOrPro {
                                    Button(role: .destructive) { settings.remoteBindings.remove(key) } label: { Label(L("删除"), systemImage: "trash") }
                                }
                            }
                    }
                }
                Text(L("拍摄模式支持音量键遥控（iOS 17.2 及以上）。")).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
                .accessibilityElement(children: .contain).accessibilityIdentifier("remote-screen")
                .background(RemoteControl(cameraEnabled: false, keysEnabled: conflict == nil && !showPaywall && offer == nil,
                                          bindings: settings.remoteBindings, learning: true, onKey: received, onCapture: {}).frame(width: 1, height: 1))
                .navigationTitle(L("测试翻页笔"))
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeRemoteTest") } }
                .alert(L("这个按键已有动作"), isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
                    Button(L("重新绑定")) { if let conflict { bind(conflict, replace: true) }; conflict = nil }
                    Button(L("取消"), role: .cancel) { conflict = nil }
                }
                .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(purchases) }
                .premiumOffer($offer, source: "key-learning")
        }
    }

    private func received(_ key: String) {
        lastKey = RemoteControl.name(key)
        guard learning else { return }
        if let action = settings.remoteBindings.action(for: key), action != chosen { conflict = key }
        else { bind(key, replace: false) }
    }

    private func bind(_ key: String, replace: Bool) {
        var value = settings.remoteBindings
        guard value.assign(key, to: chosen, replace: replace) else { return }
        if preview {
            guard purchases.canPreview(.remote) else { showPaywall = true; learning = false; return }
            purchases.remotePreviewArmed = true
        }
        settings.remoteBindings = value
        learning = false
    }
}
