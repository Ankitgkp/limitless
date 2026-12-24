import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit
import TrackpadBridge

@main
@MainActor
final class TrackpadProbe: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let status = NSMenuItem(title: "Off", action: nil, keyEquivalent: "")
    private let panel = SliderPanel()
    private lazy var input = SliderInput { [weak self] in
        DispatchQueue.main.async { self?.scheduleRender() }
    }
    private var render: DispatchWorkItem?
    private var displayedReading: EdgeSlider.Reading?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var wantsEnabled = false
    private var sleeping = false
    private var sessionInactive = false
    private var permissionCheck: Timer?
    private var restart: DispatchWorkItem?
    private var notificationPort: IONotificationPortRef?
    private var deviceAdded: io_iterator_t = 0
    private var deviceRemoved: io_iterator_t = 0
    private var diagnostics: URL?
    private var setupWindow: NSWindow?
    private let setupStatus = NSTextField(wrappingLabelWithString: "Off")
    private var rightCommandDown = false
    private var filterCount = 0
    private var cursorWasSampled = false
    private var maximumCursorDrift: CGFloat = 0

    static func main() {
        if CommandLine.arguments == [CommandLine.arguments[0], "--probe"] {
            let count = TPStart(nil, { _, _, width, height in
                print(String(format: "Sensor surface: %.2f × %.2f mm", Double(width), Double(height)))
            }, nil)
            TPStop()
            print("Supported trackpad streams started: \(count)")
            exit(count > 0 ? EXIT_SUCCESS : EXIT_FAILURE)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TrackpadProbe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--diagnostics"), arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            if FileManager.default.createFile(atPath: url.path, contents: Data()) {
                diagnostics = url
                record("Diagnostic mode ready")
            }
        }
        statusItem.button?.image = NSImage(systemSymbolName: "trackpad", accessibilityDescription: "Trackpad Probe")
        statusItem.button?.toolTip = "Trackpad Probe"
        statusItem.menu = menu
        menu.addItem(status)
        menu.addItem(.separator())
        addItem("Slider Settings…", #selector(showSetupWindow))
        addItem("Enable Right Command Slider", #selector(enable))
        addItem("Disable Slider", #selector(disable))
        addItem("Refresh Trackpads", #selector(refresh))
        menu.addItem(.separator())
        addItem("Quit Trackpad Probe", #selector(quit), key: "q")

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        watchTrackpads()
        showSetupWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        disable()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let notificationPort { IONotificationPortDestroy(notificationPort) }
        if deviceAdded != 0 { IOObjectRelease(deviceAdded) }
        if deviceRemoved != 0 { IOObjectRelease(deviceRemoved) }
    }

    private func addItem(_ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    private let sensitivity = NSPopUpButton()

    @objc private func sensitivityChanged() {
        let index = sensitivity.indexOfSelectedItem
        let gains: [Float] = [0.25, 0.5, 0.75, 1]
        guard gains.indices.contains(index) else { return }
        input.setSensitivity(gains[index])
        UserDefaults.standard.set(index, forKey: "sliderGainIndex")
    }

    @objc private func showSetupWindow() {
        // Settings needs a regular app for focus. Closing it returns to menu bar only.
        NSApp.setActivationPolicy(.regular)
        if let setupWindow {
            setupWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 212),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Trackpad Probe"
        window.isReleasedWhenClosed = false

        let instructions = NSTextField(wrappingLabelWithString:
            "Enable the slider, then hold Right Command and slide one finger along the right edge of the trackpad.")
        let enableButton = NSButton(title: "Enable Right Command Slider", target: self, action: #selector(enable))
        let disableButton = NSButton(title: "Disable", target: self, action: #selector(disable))
        let buttons = NSStackView(views: [enableButton, disableButton])
        sensitivity.addItems(withTitles: ["25 points", "50 points", "75 points", "100 points"])
        let saved = UserDefaults.standard.object(forKey: "sliderGainIndex") as? Int ?? 1
        sensitivity.selectItem(at: (0...3).contains(saved) ? saved : 1)
        sensitivity.target = self
        sensitivity.action = #selector(sensitivityChanged)
        let gainRow = NSStackView(views: [NSTextField(labelWithString: "Change per full-height swipe"), sensitivity])
        let stack = NSStackView(views: [instructions, setupStatus, gainRow, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            instructions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            setupStatus.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        window.delegate = self
        setupWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private func setStatus(_ text: String) {
        status.title = text
        setupStatus.stringValue = text
    }

    @objc private func enable() {
        wantsEnabled = true
        start(prompt: true)
    }

    @objc private func disable() {
        wantsEnabled = false
        stop()
        setStatus("Off")
    }

    @objc private func refresh() {
        if wantsEnabled { start(prompt: false) }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func workspaceChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.willSleepNotification:
            sleeping = true
        case NSWorkspace.didWakeNotification:
            sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification:
            sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification:
            sessionInactive = false
        default:
            return
        }
        if sleeping || sessionInactive {
            stop()
            if wantsEnabled { setStatus("Paused") }
        } else {
            scheduleRestart()
        }
    }

    private func start(prompt: Bool) {
        stop()
        guard !sleeping, !sessionInactive else { return }
        guard AXIsProcessTrusted() else {
            setStatus("Allow Accessibility, then enable again")
            if prompt {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            return
        }

        let types: [CGEventType] = [.flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: Self.handleEvent, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            if !CGPreflightListenEventAccess() {
                setStatus("Allow Input Monitoring, then enable again")
                if prompt { _ = CGRequestListenEventAccess() }
            } else {
                setStatus("Could not start input filter")
            }
            return
        }

        sensitivityChanged()
        let count = TPStart(Self.handleTouch, Self.handleSurface, Unmanaged.passUnretained(input).toOpaque())
        guard count > 0 else {
            CFMachPortInvalidate(tap)
            TPStop()
            setStatus(count < 0 ? "Touch framework unavailable" : "No trackpad with usable sensor dimensions")
            return
        }

        self.tap = tap
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        watchPermission()
        setStatus("On · \(count) \(count == 1 ? "trackpad" : "trackpads")")
        let surfaces = input.surfaceSummary()
        setupStatus.stringValue = "\(status.title) · Sensor \(surfaces)"
        record("Input filter enabled with \(count) device stream(s) · Sensor \(surfaces)")
    }

    // An active tap left behind after Accessibility is revoked can block input system-wide.
    private func watchPermission() {
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(checkPermission),
                          userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        permissionCheck = timer
    }

    @objc private func checkPermission() {
        guard !AXIsProcessTrusted() else { return }
        wantsEnabled = false
        stop()
        setStatus("Accessibility was turned off · allow it, then enable again")
        record("Input filter stopped because Accessibility was revoked")
    }

    private func stop() {
        permissionCheck?.invalidate()
        permissionCheck = nil
        restart?.cancel()
        restart = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        self.tap = nil
        tapSource = nil
        TPStop()
        input.reset()
        rightCommandDown = false
        _ = input.endTrial()
        hidePanel()
    }

    private nonisolated static let handleTouch: TPFrameHandler = { context, device, contacts, finger, x, y, began in
        guard let context else { return }
        let input = Unmanaged<SliderInput>.fromOpaque(context).takeUnretainedValue()
        input.frame(device: device, contacts: contacts, finger: finger, x: x, y: y, began: began)
    }

    private nonisolated static let handleSurface: TPSurfaceHandler = { context, device, width, height in
        guard let context else { return }
        let input = Unmanaged<SliderInput>.fromOpaque(context).takeUnretainedValue()
        input.registerSurface(device: device, width: width, height: height)
    }

    private nonisolated static let handleEvent: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let app = Unmanaged<TrackpadProbe>.fromOpaque(context).takeUnretainedValue()
        let flags = type == .flagsChanged ? event.flags.rawValue : 0
        let key = type == .flagsChanged ? event.getIntegerValueField(.keyboardEventKeycode) : 0
        let isMomentum = type == .scrollWheel && event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        let suppress = MainActor.assumeIsolated {
            app.filter(type, flags: flags, key: key, isMomentum: isMomentum)
        }
        return suppress ? nil : Unmanaged.passUnretained(event)
    }

    private func filter(_ type: CGEventType, flags: UInt64, key: Int64, isMomentum: Bool) -> Bool {
        switch type {
        case .flagsChanged:
            let command = CGEventFlags(rawValue: flags).contains(.maskCommand)
            guard key == kVK_RightCommand || !command else { return false }
            // Quartz includes the device-specific Right Command bit in flagsChanged.
            let held = command && (flags & 0x10) != 0
            if diagnostics != nil && key == kVK_RightCommand {
                finishOrStartTrial(held: held, flags: flags)
            }
            input.setHeld(held)
            if !held { hidePanel() }
        case .mouseMoved:
            let suppress = input.suppressMotion()
            if diagnostics != nil && suppress { filterCount += 1 }
            return suppress
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            if isMomentum { return false }
            input.cancel()
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            input.reset()
            hidePanel()
            setStatus("Input filter disabled · enable to resume")
            record("Input filter disabled by macOS: \(type.rawValue)")
            wantsEnabled = false
            DispatchQueue.main.async { [weak self] in
                if let self, !self.wantsEnabled { self.stop() }
            }
        default:
            break
        }
        return false
    }

    private func finishOrStartTrial(held: Bool, flags: UInt64) {
        let state = "Right Command flags=0x\(String(flags, radix: 16)) armed=\(held)"
        DispatchQueue.main.async { [weak self] in self?.record(state) }
        if held && !rightCommandDown {
            filterCount = 0
            cursorWasSampled = false
            maximumCursorDrift = 0
            input.startTrial()
        } else if !held, let counts = input.endTrial() {
            let cursor = cursorWasSampled ? String(format: "%.2fpt", maximumCursorDrift) : "unobserved"
            let summary = "Touch frames=\(counts.frames) oneFinger=\(counts.oneFinger) began=\(counts.began) edge=\(counts.rightEdge) edgeBegan=\(counts.rightEdgeBegan) ready=\(counts.ready) captured=\(counts.captured) filteredMoves=\(filterCount) cursorDrift=\(cursor)"
            DispatchQueue.main.async { [weak self] in self?.record(summary) }
        }
        rightCommandDown = held
    }

    private func record(_ line: String) {
        guard let diagnostics, let file = try? FileHandle(forWritingTo: diagnostics) else { return }
        defer { try? file.close() }
        do {
            try file.seekToEnd()
            try file.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            NSLog("Trackpad Probe could not write its diagnostics")
        }
    }

    private func scheduleRender(after delay: TimeInterval = 1.0 / 60) {
        guard tap != nil, render == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.render = nil
            if let reading = self.input.reading() {
                // Session event filtering can miss movement already applied by WindowServer.
                // Compare and restore in Quartz coordinates only during a live edge contact.
                let anchor = self.input.activeAnchor()
                if let anchor, let cursor = CGEvent(source: nil)?.location {
                    self.cursorWasSampled = true
                    let drift = hypot(cursor.x - anchor.x, cursor.y - anchor.y)
                    self.maximumCursorDrift = max(self.maximumCursorDrift, drift)
                    if drift > 0, self.input.activeAnchor() == anchor {
                        CGWarpMouseCursorPosition(anchor)
                        // A warp makes macOS ignore hardware motion briefly unless this follows it.
                        CGAssociateMouseAndMouseCursorPosition(1)
                    }
                }
                if self.displayedReading != reading {
                    self.panel.show(reading)
                    self.displayedReading = reading
                }
                // A held value needs no refresh until the next touch or key release.
                if anchor != nil || reading.captured { self.scheduleRender() }
            } else {
                self.hidePanel()
            }
        }
        render = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hidePanel() {
        render?.cancel()
        render = nil
        displayedReading = nil
        panel.hide()
    }

    private func scheduleRestart() {
        guard wantsEnabled, !sleeping, !sessionInactive else { return }
        restart?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        restart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func watchTrackpads() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        if IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
                                            Self.devicesChanged, context, &deviceAdded) == KERN_SUCCESS {
            Self.drain(deviceAdded)
        }
        if IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("AppleMultitouchDevice"),
                                            Self.devicesChanged, context, &deviceRemoved) == KERN_SUCCESS {
            Self.drain(deviceRemoved)
        }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let device = IOIteratorNext(iterator), device != 0 { IOObjectRelease(device) }
    }

    private nonisolated static let devicesChanged: IOServiceMatchingCallback = { context, iterator in
        drain(iterator)
        guard let context else { return }
        let app = Unmanaged<TrackpadProbe>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated {
            app.scheduleRestart()
        }
    }
}
