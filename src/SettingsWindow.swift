import AppKit

/// The settings window. Everything it edits goes through `SettingsStore`, which
/// posts a change notification; the app delegate applies it live, so the snow keeps
/// falling while a slider is dragged.
final class SettingsWindowController: NSWindowController {

    private let store: SettingsStore
    private var displayStack: NSStackView?
    private var meltRow: NSView?
    private var meltBox: NSButton?

    init(store: SettingsStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 540),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Icefall Settings"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.contentView = buildContent()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsWindowController is created in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func show() {
        refreshControls()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Layout

    private func buildContent() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(section("Snow"))
        stack.addArrangedSubview(row("Amount", amountControl()))
        stack.addArrangedSubview(row("Wind", windControl()))
        stack.addArrangedSubview(row("Crystal size", sizeControl()))

        stack.addArrangedSubview(section("Windows"))
        stack.addArrangedSubview(row("Snow on windows", windowSnowControl()))

        let melt = row("Slow melt", meltControl())
        meltRow = melt
        stack.addArrangedSubview(melt)

        stack.addArrangedSubview(row("Draw", layerControl()))
        stack.addArrangedSubview(row("Keep clear of edges", edgeControl()))

        stack.addArrangedSubview(section("Displays"))
        let displays = NSStackView()
        displays.orientation = .vertical
        displays.alignment = .leading
        displays.spacing = 6
        displayStack = displays
        stack.addArrangedSubview(displays)
        fillDisplays()

        stack.addArrangedSubview(section("Behaviour"))
        stack.addArrangedSubview(row("Start at login", loginControl()))
        stack.addArrangedSubview(row("Pause when idle", idleControl()))
        stack.addArrangedSubview(row("Pause in Low Power Mode", lowPowerControl()))
        stack.addArrangedSubview(row("Renderer", engineControl()))

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -20),
        ])
        return container
    }

    private func section(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        return label
    }

    private func row(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.widthAnchor.constraint(equalToConstant: 140).isActive = true

        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    // MARK: - Controls

    private func amountControl() -> NSView {
        let control = NSSegmentedControl(
            labels: ["Light", "Medium", "Blizzard"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(amountChanged(_:))
        )
        control.selectedSegment = store.intensity
        return control
    }

    private func windControl() -> NSView {
        let slider = NSSlider(value: store.wind, minValue: 0, maxValue: 1, target: self, action: #selector(windChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        return slider
    }

    private func sizeControl() -> NSView {
        let slider = NSSlider(
            value: store.flakeSize,
            minValue: Double(SnowConfig.minimumScale),
            maxValue: Double(SnowConfig.maximumScale),
            target: self,
            action: #selector(sizeChanged(_:))
        )
        slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        return slider
    }

    private func windowSnowControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Flakes settle on the top edge of windows", target: self, action: #selector(windowSnowChanged(_:)))
        box.state = store.windowSnow ? .on : .off
        return box
    }

    private func meltControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Piles slowly melt away", target: self, action: #selector(meltChanged(_:)))
        box.state = store.slowMelt ? .on : .off
        box.isEnabled = store.windowSnow
        meltBox = box
        return box
    }

    private func layerControl() -> NSView {
        let control = NSSegmentedControl(
            labels: ["Behind windows", "Above everything"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(layerChanged(_:))
        )
        control.selectedSegment = store.aboveWindows ? 1 : 0
        return control
    }

    private func edgeControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Stay off the menu bar and Dock", target: self, action: #selector(edgeChanged(_:)))
        box.state = store.avoidEdges ? .on : .off
        return box
    }

    private func loginControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Open Icefall when I log in", target: self, action: #selector(loginChanged(_:)))
        box.state = LoginItem.isEnabled ? .on : .off
        return box
    }

    private func idleControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Stop drawing after 5 minutes without input", target: self, action: #selector(idleChanged(_:)))
        box.state = store.pauseWhenIdle ? .on : .off
        return box
    }

    private func lowPowerControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Stop drawing while macOS is saving energy", target: self, action: #selector(lowPowerChanged(_:)))
        box.state = store.pauseInLowPower ? .on : .off
        return box
    }

    private func engineControl() -> NSView {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Automatic", "GPU (Metal)", "CPU (Core Graphics)"])
        switch store.engine {
        case .auto: popup.selectItem(at: 0)
        case .metal: popup.selectItem(at: 1)
        case .cpu: popup.selectItem(at: 2)
        }
        popup.target = self
        popup.action = #selector(engineChanged(_:))
        return popup
    }

    private func fillDisplays() {
        guard let displayStack else { return }
        for view in displayStack.arrangedSubviews {
            displayStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let screens = NSScreen.screens
        guard screens.count > 1 else {
            let label = NSTextField(labelWithString: "One display connected — snow follows it automatically.")
            label.font = .systemFont(ofSize: 11)
            label.textColor = .tertiaryLabelColor
            displayStack.addArrangedSubview(label)
            return
        }
        for screen in screens {
            let title = screen.localizedName
            let box = NSButton(checkboxWithTitle: title, target: self, action: #selector(displayChanged(_:)))
            box.state = store.isEnabled(screen) ? .on : .off
            box.toolTip = "\(Int(screen.frame.width)) × \(Int(screen.frame.height))"
            displayStack.addArrangedSubview(box)
        }
    }

    private func refreshControls() {
        fillDisplays()
        meltBox?.isEnabled = store.windowSnow
        meltRow?.alphaValue = store.windowSnow ? 1 : 0.5
    }

    @objc private func screensChanged() {
        refreshControls()
    }

    // MARK: - Actions

    @objc private func amountChanged(_ sender: NSSegmentedControl) {
        store.intensity = sender.selectedSegment
    }

    @objc private func windChanged(_ sender: NSSlider) {
        store.wind = sender.doubleValue
    }

    @objc private func sizeChanged(_ sender: NSSlider) {
        store.flakeSize = sender.doubleValue
    }

    @objc private func windowSnowChanged(_ sender: NSButton) {
        store.windowSnow = sender.state == .on
        refreshControls()
    }

    @objc private func meltChanged(_ sender: NSButton) {
        store.slowMelt = sender.state == .on
    }

    @objc private func layerChanged(_ sender: NSSegmentedControl) {
        store.aboveWindows = sender.selectedSegment == 1
    }

    @objc private func edgeChanged(_ sender: NSButton) {
        store.avoidEdges = sender.state == .on
    }

    @objc private func idleChanged(_ sender: NSButton) {
        store.pauseWhenIdle = sender.state == .on
    }

    @objc private func lowPowerChanged(_ sender: NSButton) {
        store.pauseInLowPower = sender.state == .on
    }

    @objc private func engineChanged(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1: store.engine = .metal
        case 2: store.engine = .cpu
        default: store.engine = .auto
        }
    }

    @objc private func displayChanged(_ sender: NSButton) {
        guard let index = displayStack?.arrangedSubviews.firstIndex(of: sender),
              index < NSScreen.screens.count
        else { return }
        store.setEnabled(sender.state == .on, for: NSScreen.screens[index])
    }

    @objc private func loginChanged(_ sender: NSButton) {
        let enabled = sender.state == .on
        do {
            try LoginItem.setEnabled(enabled)
            if enabled && LoginItem.needsApproval {
                let alert = NSAlert()
                alert.messageText = "Approve Icefall in Login Items"
                alert.informativeText = "macOS needs your approval before Icefall can open at login. System Settings → General → Login Items."
                alert.runModal()
            }
        } catch {
            sender.state = enabled ? .off : .on
            let alert = NSAlert()
            alert.messageText = "Couldn’t \(enabled ? "turn on" : "turn off") Start at login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
