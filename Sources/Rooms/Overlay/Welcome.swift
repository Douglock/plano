import AppKit

@MainActor
final class Welcome: NSObject {
    private let panel = WelcomePanel(contentRect: NSRect(x: 0, y: 0, width: 490, height: 340),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private enum Step { case permission, windows }
    private var step = Step.permission
    private var shortcut = ""
    private let status = NSTextField(wrappingLabelWithString: "")
    private var onAllow: () -> Void = {}
    private var onCheck: () -> Bool = { false }
    private var onStart: () -> Void = {}
    private var onArrange: () -> Void = {}
    private var allowed = false
    /// Looks for the access while System Settings is in front, so nobody has to come back
    /// and ask.
    private var watch: Timer?

    /// The guide was closed with the access already given: it has done its job.
    var onClose: (_ allowed: Bool) -> Void = { _ in }

    func show(shortcut: String, needsAccess: Bool, onAllow: @escaping () -> Void,
              onCheck: @escaping () -> Bool, onArrange: @escaping () -> Void, onStart: @escaping () -> Void) {
        self.onArrange = onArrange
        self.onAllow = onAllow
        self.onCheck = onCheck
        self.onStart = onStart
        panel.title = "Plano"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        self.shortcut = shortcut
        // The language follows the Mac (Settings changes it), so the guide starts at access.
        step = .permission
        status.stringValue = ""
        allowed = !needsAccess
        render()
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.onClose = { [weak self] in
            guard let self else { return }
            stopWatching()
            onClose(allowed)
        }
        stopWatching()
        guard needsAccess else { return }
        watch = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func stopWatching() {
        watch?.invalidate()
        watch = nil
    }

    private func look() {
        guard panel.isVisible, !allowed else { stopWatching(); return }
        guard onCheck() else { return }
        updateAccess(true)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func render() {
        let title = NSTextField(labelWithString: "")
        title.font = .systemFont(ofSize: 25, weight: .semibold)
        let intro = NSTextField(wrappingLabelWithString: "")
        intro.font = .systemFont(ofSize: 14)
        let actions = NSStackView()
        actions.spacing = 8
        let stack = NSStackView()
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(intro)
        switch step {
        case .permission:
            title.stringValue = allowed ? L("Boas-vindas ao Plano", "Welcome to Plano") : L("Permitir acesso às janelas", "Allow window access")
            intro.stringValue = allowed
                ? L("O Plano já tem acesso para mover e redimensionar suas janelas.", "Plano already has access to move and resize your windows.")
                : L("O Plano arruma as janelas dos outros apps, e o macOS só deixa com a sua permissão. Nada sai do seu Mac.\n\nNos Ajustes do Sistema, abra \(AX.permissionLocation). Ative o Plano. Se ele não aparecer, clique em + e escolha Plano em Aplicativos. Este guia percebe sozinho quando você liberar.", "Plano arranges the windows of your other apps, and macOS only allows that with your permission. Nothing leaves your Mac.\n\nIn System Settings, open \(AX.permissionLocation). Enable Plano. If it’s missing, click + and select Plano from Applications. This guide notices by itself when you allow it.")
            if allowed {
                actions.addArrangedSubview(button(L("Continuar", "Continue"), #selector(windowsStep)))
            } else {
                actions.addArrangedSubview(button(L("Abrir Ajustes", "Open Settings"), #selector(allow)))
                actions.addArrangedSubview(button(L("Verificar acesso", "Check Access"), #selector(check)))
                stack.addArrangedSubview(status)
            }
        case .windows:
            title.stringValue = L("Organize suas primeiras janelas", "Arrange your first windows")
            intro.stringValue = L("Deixe duas ou três janelas à vista e clique em Organizar lado a lado. Nada se perde: o aviso que aparece tem o botão Desfazer.", "Keep two or three windows in view and click Arrange Side by Side. Nothing is lost: the notice that appears has an Undo button.")
            let hint = NSTextField(wrappingLabelWithString: L("Depois, use \(shortcut) ou o ícone do Plano na barra de menus para escolher outros layouts e salvar espaços.", "Afterwards, use \(shortcut) or the Plano icon in the menu bar to choose other layouts and save spaces."))
            hint.textColor = .secondaryLabelColor
            stack.addArrangedSubview(hint)
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            actions.addArrangedSubview(button(L("Voltar", "Back"), #selector(permission)))
            actions.addArrangedSubview(button(L("Ver outros layouts", "See Other Layouts"), #selector(start)))
            let arrange = button(L("Organizar lado a lado", "Arrange Side by Side"), #selector(arrangeNow))
            arrange.keyEquivalent = "\r"
            actions.addArrangedSubview(arrange)
        }
        stack.addArrangedSubview(actions)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        let content = NSView()
        content.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            intro.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        panel.contentView = content
    }

    func updateAccess(_ allowed: Bool) {
        guard self.allowed != allowed else { return }
        self.allowed = allowed
        if allowed { stopWatching() }
        if step == .permission { render() }
    }

    @objc private func permission() {
        allowed = onCheck()
        status.stringValue = ""
        step = .permission
        render()
    }
    @objc private func windowsStep() { step = .windows; render() }

    private func button(_ title: String, _ selector: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: selector)
        button.bezelStyle = .push
        return button
    }

    @objc private func allow() { onAllow() }
    @objc private func check() {
        updateAccess(onCheck())
        if !allowed {
            status.stringValue = L("O macOS ainda não liberou esta cópia. Nos Ajustes, selecione Plano em Aplicativos.", "macOS hasn't granted access to this copy yet. In System Settings, select Plano from Applications.")
        }
    }
    @objc private func start() { panel.orderOut(nil); onStart() }
    @objc private func arrangeNow() { panel.orderOut(nil); onArrange() }
}

private final class WelcomePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onClose: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        super.close()
        onClose()
    }
}
