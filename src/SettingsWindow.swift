import AppKit

/// The settings stack is taller than the window; a flipped document view makes
/// the scroll view start at the top.
private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

/// The settings window. Everything it edits goes through `SettingsStore`, which
/// posts a change notification; the app delegate applies it live, so the snow keeps
/// falling while a slider is dragged.
final class SettingsWindowController: NSWindowController {

    private let store: SettingsStore
    private var displayStack: NSStackView?
    private var windowSnowRow: NSView?
    private var windowSnowBox: NSButton?
    private var meltRow: NSView?
    private var meltBox: NSButton?
    private var amountIcon: NSImageView?
    private var dockSnowBox: NSButton?
    private var dockWidthSlider: NSSlider?
    private var dockTopSlider: NSSlider?
    private var dockEdgeBox: NSButton?
    private var dockCalibrationRows: [NSView] = []
    private var automaticCleanerBox: NSButton?
    private var cleanerIntervalSlider: NSSlider?
    private var cleanerRows: [NSView] = []
    private var interactionModePopup: NSPopUpButton?
    private var followReduceMotionBox: NSButton?
    private var christmasLightsBox: NSButton?
    private var diwaliDiyasBox: NSButton?
    private var diwaliRangoliBox: NSButton?
    private var showDockIconBox: NSButton?
    private var focusLengthLabel: NSTextField?
    private var breakLengthLabel: NSTextField?
    private var longBreakLengthLabel: NSTextField?
    private var focusAutoClearBox: NSButton?
    private var focusShowTimeBox: NSButton?
    private var focusSoundBox: NSButton?

    init(store: SettingsStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 660),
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
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Layout

    private func buildContent() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(section("Snow"))
        stack.addArrangedSubview(row("Weather", weatherControl()))
        stack.addArrangedSubview(row("Amount", amountControl()))
        stack.addArrangedSubview(row("Wind", windControl()))
        stack.addArrangedSubview(row("Crystal size", sizeControl()))

        stack.addArrangedSubview(section("Windows"))
        let snowOnWindows = row("Snow on windows", windowSnowControl())
        windowSnowRow = snowOnWindows
        stack.addArrangedSubview(snowOnWindows)

        let melt = row("Slow melt", meltControl())
        meltRow = melt
        stack.addArrangedSubview(melt)

        stack.addArrangedSubview(row("Draw", layerControl()))
        stack.addArrangedSubview(row("Keep clear of edges", edgeControl()))

        stack.addArrangedSubview(section("Dock"))
        stack.addArrangedSubview(row("Snow on Dock", dockSnowControl()))
        let dockWidthRow = row("Dock width", dockWidthControl())
        dockCalibrationRows.append(dockWidthRow)
        stack.addArrangedSubview(dockWidthRow)
        let dockTopRow = row("Dock top adjustment", dockTopControl())
        dockCalibrationRows.append(dockTopRow)
        stack.addArrangedSubview(dockTopRow)
        let dockEdgeRow = row("Show Dock edge", dockEdgeControl())
        dockCalibrationRows.append(dockEdgeRow)
        stack.addArrangedSubview(dockEdgeRow)

        stack.addArrangedSubview(section("Cleaner"))
        stack.addArrangedSubview(row("Automatic cleaner", automaticCleanerControl()))
        let cleanerIntervalRow = row("Cleaner interval", cleanerIntervalControl())
        cleanerRows.append(cleanerIntervalRow)
        stack.addArrangedSubview(cleanerIntervalRow)

        stack.addArrangedSubview(section("Decorations"))
        stack.addArrangedSubview(row("Christmas lights", christmasLightsControl()))
        stack.addArrangedSubview(row("Diwali diyas", diwaliDiyasControl()))
        stack.addArrangedSubview(row("Rangoli", diwaliRangoliControl()))

        stack.addArrangedSubview(section("Focus Snow"))
        stack.addArrangedSubview(row("Focus length", focusLengthControl()))
        stack.addArrangedSubview(row("Break length", breakLengthControl()))
        stack.addArrangedSubview(row("Long break length", longBreakLengthControl()))
        stack.addArrangedSubview(row("Focus options", focusTogglesControl()))

        stack.addArrangedSubview(section("Displays"))
        let displays = NSStackView()
        displays.orientation = .vertical
        displays.alignment = .leading
        displays.spacing = 6
        displayStack = displays
        stack.addArrangedSubview(displays)
        fillDisplays()

        stack.addArrangedSubview(section("Behaviour"))
        stack.addArrangedSubview(row("Interaction mode", interactionModeControl()))
        stack.addArrangedSubview(row("Show Dock icon", showDockIconControl()))
        stack.addArrangedSubview(row("Follow Reduce Motion", followReduceMotionControl()))
        stack.addArrangedSubview(row("Start at login", loginControl()))
        stack.addArrangedSubview(row("Pause when idle", idleControl()))
        stack.addArrangedSubview(row("Pause in Low Power Mode", lowPowerControl()))
        stack.addArrangedSubview(row("Renderer", engineControl()))

        let container = FlippedContentView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Overlay scrollers keep the content at the window's full width instead of
        // reserving 17 pt on the right of every control.
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = container
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            container.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            container.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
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
        // A weather icon that follows the selected weather, then a slider that
        // scales every effect from 1× to 5×.
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyDown
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        amountIcon = icon
        updateAmountIcon()

        let slider = NSSlider(value: Double(store.intensity + 1), minValue: 1, maxValue: 5, target: self, action: #selector(amountChanged(_:)))
        slider.numberOfTickMarks = 5
        slider.allowsTickMarkValuesOnly = true
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true

        let stack = NSStackView(views: [icon, slider])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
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

    private func weatherControl() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: Weather.allCases.map(\.title))
        popup.selectItem(at: Weather.allCases.firstIndex(of: store.weather) ?? 0)
        popup.target = self
        popup.action = #selector(weatherChanged(_:))

        let flashSlider = NSSlider(value: store.lightningFlashIntensity, minValue: 0, maxValue: 100, target: self, action: #selector(flashIntensityChanged(_:)))
        flashSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        flashSlider.toolTip = "Lightning flash intensity (0-100%)"
        flashSlider.tag = 1
        self.flashSlider = flashSlider

        let thunderBox = NSButton(checkboxWithTitle: "Thunder sound", target: self, action: #selector(thunderToggled(_:)))
        thunderBox.state = store.enableThunder ? .on : .off
        thunderBox.tag = 2
        self.thunderBox = thunderBox

        stack.addArrangedSubview(popup)
        stack.addArrangedSubview(flashSlider)
        stack.addArrangedSubview(thunderBox)

        return stack
    }

    private var flashSlider: NSSlider!
    private var thunderBox: NSButton!

    private func windowSnowControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Flakes settle on the top edge of windows", target: self, action: #selector(windowSnowChanged(_:)))
        box.state = store.windowSnow ? .on : .off
        windowSnowBox = box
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

    private func dockSnowControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Settle on the Dock and the screen bottom", target: self, action: #selector(dockSnowChanged(_:)))
        box.state = store.dockSnow ? .on : .off
        dockSnowBox = box
        return box
    }

    private func dockWidthControl() -> NSView {
        let slider = NSSlider(value: store.dockWidth, minValue: 0.1, maxValue: 1, target: self, action: #selector(dockWidthChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        slider.toolTip = "How much of the screen width the Dock covers"
        dockWidthSlider = slider
        return slider
    }

    private func dockTopControl() -> NSView {
        let slider = NSSlider(value: store.dockTopAdjustment, minValue: -30, maxValue: 30, target: self, action: #selector(dockTopChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        slider.toolTip = "Nudge the detected Dock top up or down"
        dockTopSlider = slider
        return slider
    }

    private func dockEdgeControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Draw a green line where the Dock top is", target: self, action: #selector(dockEdgeChanged(_:)))
        box.state = store.showDockEdge ? .on : .off
        dockEdgeBox = box
        return box
    }

    private func interactionModeControl() -> NSView {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: InteractionMode.allCases.map(\.title))
        popup.selectItem(at: InteractionMode.allCases.firstIndex(of: store.interactionMode) ?? 0)
        popup.target = self
        popup.action = #selector(interactionModeChanged(_:))
        interactionModePopup = popup
        return popup
    }

    private func followReduceMotionControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Use macOS Reduce Motion when it is on", target: self, action: #selector(followReduceMotionChanged(_:)))
        box.state = store.followReduceMotion ? .on : .off
        followReduceMotionBox = box
        return box
    }

    private func focusLengthControl() -> NSView {
        let (control, label) = minutesSlider(
            value: store.focusMinutes,
            range: 1...180,
            action: #selector(focusLengthChanged(_:))
        )
        focusLengthLabel = label
        return control
    }

    private func breakLengthControl() -> NSView {
        let (control, label) = minutesSlider(
            value: store.shortBreakMinutes,
            range: 1...60,
            action: #selector(breakLengthChanged(_:))
        )
        breakLengthLabel = label
        return control
    }

    private func longBreakLengthControl() -> NSView {
        let (control, label) = minutesSlider(
            value: store.longBreakMinutes,
            range: 1...120,
            action: #selector(longBreakLengthChanged(_:))
        )
        longBreakLengthLabel = label
        return control
    }

    private func minutesSlider(value: Int, range: ClosedRange<Int>, action: Selector) -> (NSView, NSTextField) {
        let slider = NSSlider(
            value: Double(value),
            minValue: Double(range.lowerBound),
            maxValue: Double(range.upperBound),
            target: self,
            action: action
        )
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        slider.toolTip = "Minutes, rounded to the nearest minute"

        let label = NSTextField(labelWithString: "\(value)m")
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 34).isActive = true

        let stack = NSStackView(views: [slider, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return (stack, label)
    }

    private func focusTogglesControl() -> NSView {
        let auto = NSButton(checkboxWithTitle: "Auto-clear", target: self, action: #selector(focusAutoClearChanged(_:)))
        auto.state = store.focusAutoClear ? .on : .off
        auto.toolTip = "Run the plow when a focus session turns into a break"
        focusAutoClearBox = auto

        let show = NSButton(checkboxWithTitle: "Show time", target: self, action: #selector(focusShowTimeChanged(_:)))
        show.state = store.focusShowTime ? .on : .off
        show.toolTip = "Show the remaining minutes in the menu bar"
        focusShowTimeBox = show

        let sound = NSButton(checkboxWithTitle: "Sound", target: self, action: #selector(focusSoundChanged(_:)))
        sound.state = store.focusSound ? .on : .off
        sound.toolTip = "Play a system sound when a focus session or break ends"
        focusSoundBox = sound

        let stack = NSStackView(views: [auto, show, sound])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 14
        return stack
    }

    private func christmasLightsControl() -> NSView {
        let box = NSButton(
            checkboxWithTitle: "Light strand on window edges (warm for Diwali)",
            target: self,
            action: #selector(christmasLightsChanged(_:))
        )
        box.state = store.christmasLights ? .on : .off
        christmasLightsBox = box
        return box
    }

    private func diwaliDiyasControl() -> NSView {
        let box = NSButton(
            checkboxWithTitle: "Place clay lamps on visible window edges",
            target: self,
            action: #selector(diwaliDiyasChanged(_:))
        )
        box.state = store.diwaliDiyas ? .on : .off
        box.toolTip = "Diyas are not draggable; Clear Objects removes them"
        diwaliDiyasBox = box
        return box
    }

    private func diwaliRangoliControl() -> NSView {
        let box = NSButton(
            checkboxWithTitle: "Petal band at the screen bottom or Dock",
            target: self,
            action: #selector(diwaliRangoliChanged(_:))
        )
        box.state = store.diwaliRangoli ? .on : .off
        diwaliRangoliBox = box
        return box
    }

    private func showDockIconControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Show Icefall in the Dock", target: self, action: #selector(showDockIconChanged(_:)))
        box.state = store.showDockIcon ? .on : .off
        showDockIconBox = box
        return box
    }

    private func automaticCleanerControl() -> NSView {
        let box = NSButton(checkboxWithTitle: "Run the plow on a timer", target: self, action: #selector(automaticCleanerChanged(_:)))
        box.state = store.automaticCleaner ? .on : .off
        automaticCleanerBox = box
        return box
    }

    private func cleanerIntervalControl() -> NSView {
        let slider = NSSlider(value: store.cleanerInterval, minValue: 45, maxValue: 300, target: self, action: #selector(cleanerIntervalChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        slider.toolTip = "Seconds between automatic cleaner runs"
        cleanerIntervalSlider = slider
        return slider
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
        updateAmountIcon()
        // Only snow settles on window edges, so the pile options are meaningless
        // for the other weathers.
        let snowing = store.weather == .snow
        windowSnowBox?.isEnabled = snowing
        windowSnowRow?.alphaValue = snowing ? 1 : 0.5
        meltBox?.isEnabled = snowing && store.windowSnow
        meltRow?.alphaValue = snowing && store.windowSnow ? 1 : 0.5

        let diwali = store.weather == .diwali
        christmasLightsBox?.isEnabled = snowing || diwali
        diwaliDiyasBox?.isEnabled = diwali
        diwaliRangoliBox?.isEnabled = diwali
        interactionModePopup?.isEnabled = snowing

        let dockOn = store.dockSnow
        dockSnowBox?.isEnabled = snowing
        for view in dockCalibrationRows { view.alphaValue = dockOn ? 1 : 0.5 }
        dockWidthSlider?.isEnabled = dockOn
        dockTopSlider?.isEnabled = dockOn
        dockEdgeBox?.isEnabled = dockOn

        let autoClean = store.automaticCleaner
        automaticCleanerBox?.isEnabled = snowing
        for view in cleanerRows { view.alphaValue = autoClean ? 1 : 0.5 }
        cleanerIntervalSlider?.isEnabled = autoClean

        focusLengthLabel?.stringValue = "\(store.focusMinutes)m"
        breakLengthLabel?.stringValue = "\(store.shortBreakMinutes)m"
        longBreakLengthLabel?.stringValue = "\(store.longBreakMinutes)m"
        focusAutoClearBox?.state = store.focusAutoClear ? .on : .off
        focusShowTimeBox?.state = store.focusShowTime ? .on : .off
        focusSoundBox?.state = store.focusSound ? .on : .off
        diwaliDiyasBox?.state = store.diwaliDiyas ? .on : .off
        diwaliRangoliBox?.state = store.diwaliRangoli ? .on : .off
    }

    private func updateAmountIcon() {
        let image = NSImage(systemSymbolName: store.weather.symbolName, accessibilityDescription: store.weather.title)
        image?.isTemplate = true
        amountIcon?.image = image
    }

    @objc private func screensChanged() {
        refreshControls()
    }

    // MARK: - Actions

    @objc private func weatherChanged(_ sender: NSPopUpButton) {
        let index = min(Weather.allCases.count - 1, max(0, sender.indexOfSelectedItem))
        store.weather = Weather.allCases[index]
        updateAmountIcon()
        refreshControls()
    }

    @objc private func amountChanged

    @objc private func flashIntensityChanged(_ sender: NSSlider) {
        store.lightningFlashIntensity = Int(sender.doubleValue)
    }

    @objc private func thunderToggled(_ sender: NSButton) {
        store.enableThunder = sender.state == .on
    }

    @objc private func amountChanged(_ sender: NSSlider) {
        store.intensity = Int(sender.doubleValue.rounded()) - 1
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

    @objc private func dockSnowChanged(_ sender: NSButton) {
        store.dockSnow = sender.state == .on
        refreshControls()
    }

    @objc private func dockWidthChanged(_ sender: NSSlider) {
        store.dockWidth = sender.doubleValue
    }

    @objc private func dockTopChanged(_ sender: NSSlider) {
        store.dockTopAdjustment = sender.doubleValue
    }

    @objc private func dockEdgeChanged(_ sender: NSButton) {
        store.showDockEdge = sender.state == .on
    }

    @objc private func automaticCleanerChanged(_ sender: NSButton) {
        store.automaticCleaner = sender.state == .on
        refreshControls()
    }

    @objc private func cleanerIntervalChanged(_ sender: NSSlider) {
        store.cleanerInterval = sender.doubleValue
    }

    @objc private func interactionModeChanged(_ sender: NSPopUpButton) {
        let index = min(InteractionMode.allCases.count - 1, max(0, sender.indexOfSelectedItem))
        store.interactionMode = InteractionMode.allCases[index]
    }

    @objc private func followReduceMotionChanged(_ sender: NSButton) {
        store.followReduceMotion = sender.state == .on
    }

    @objc private func christmasLightsChanged(_ sender: NSButton) {
        store.christmasLights = sender.state == .on
    }

    @objc private func diwaliDiyasChanged(_ sender: NSButton) {
        store.diwaliDiyas = sender.state == .on
    }

    @objc private func diwaliRangoliChanged(_ sender: NSButton) {
        store.diwaliRangoli = sender.state == .on
    }

    @objc private func focusLengthChanged(_ sender: NSSlider) {
        store.focusMinutes = Int(sender.doubleValue.rounded())
        focusLengthLabel?.stringValue = "\(store.focusMinutes)m"
    }

    @objc private func breakLengthChanged(_ sender: NSSlider) {
        store.shortBreakMinutes = Int(sender.doubleValue.rounded())
        breakLengthLabel?.stringValue = "\(store.shortBreakMinutes)m"
    }

    @objc private func longBreakLengthChanged(_ sender: NSSlider) {
        store.longBreakMinutes = Int(sender.doubleValue.rounded())
        longBreakLengthLabel?.stringValue = "\(store.longBreakMinutes)m"
    }

    @objc private func focusAutoClearChanged(_ sender: NSButton) {
        store.focusAutoClear = sender.state == .on
    }

    @objc private func focusShowTimeChanged(_ sender: NSButton) {
        store.focusShowTime = sender.state == .on
    }

    @objc private func focusSoundChanged(_ sender: NSButton) {
        store.focusSound = sender.state == .on
    }

    @objc private func showDockIconChanged(_ sender: NSButton) {
        store.showDockIcon = sender.state == .on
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
