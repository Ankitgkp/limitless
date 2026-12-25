import SwiftUI
import AppKit
import Combine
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
    private var tap: EventTap?
    private var filter: InputFilter?
    private var prefsChanged: AnyCancellable?
    private var frontApp = ""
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
    private let prefs = Preferences()
    private var activeLayout = Layout()
    private var armed = false
    private var displayedFeedback: PadFeedback?
    private var resultTitle = ""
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
        addItem("Trackpad Settings…", #selector(showSetupWindow))
        addItem("Enable controls", #selector(enable))
        addItem("Disable controls", #selector(disable))
        addItem("Refresh Trackpads", #selector(refresh))
        menu.addItem(.separator())
        addItem("Quit Trackpad Probe", #selector(quit), key: "q")

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // This fires before the change, so read the new values on the next pass.
        prefsChanged = prefs.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateFilter()
        }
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

    private func applyGain(_ index: Int) {
        input.setSensitivity(Float(min(3,max(0,index)) + 1) / 4)
    }

    @objc private func showSetupWindow() {
        // Settings needs a regular app for focus. Closing it returns to menu bar only.
        NSApp.setActivationPolicy(.regular)
        if let setupWindow {
            setupWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let settings = SettingsView(prefs: prefs, enable: { [weak self] in self?.enable() },
                                    disable: { [weak self] in self?.disable() },
                                    gainChanged: { [weak self] in self?.applyGain($0) })
        let window = NSWindow(contentViewController: NSHostingController(rootView: settings))
        window.setContentSize(NSSize(width: 800, height: 600))
        window.title = "Trackpad Probe"
        window.isReleasedWhenClosed = false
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
        prefs.status = text
    }

    @objc private func enable() {
        guard tap == nil else { return }
        wantsEnabled = true
        start()
        if prefs.permissionPane != nil { showSetupWindow() }
    }

    @objc private func disable() {
        wantsEnabled = false
        stop()
        setStatus("Off")
    }

    @objc private func refresh() {
        if wantsEnabled { start() }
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

    private func start() {
        stop()
        guard !sleeping, !sessionInactive else { return }
        guard AXIsProcessTrusted() else {
            prefs.permissionPane = "Privacy_Accessibility"
            setStatus("Waiting for Accessibility access")
            watchPermission()
            return
        }

        let filter = InputFilter(input: input) { [weak self] sender, change in
            DispatchQueue.main.async {
                // Ignore changes still queued from a tap that has been stopped.
                guard let self, self.filter === sender else { return }
                self.apply(change)
            }
        }
        guard let tap = EventTap(filter: filter) else {
            if !CGPreflightListenEventAccess() {
                prefs.permissionPane = "Privacy_ListenEvent"
                setStatus("Waiting for Input Monitoring access")
                watchPermission()
            } else {
                setStatus("Could not start input filter")
            }
            return
        }

        applyGain(UserDefaults.standard.object(forKey:"sliderGainIndex") as? Int ?? 1)
        let count = TPStart(Self.handleTouch, Self.handleSurface, Unmanaged.passUnretained(input).toOpaque())
        guard count > 0 else {
            tap.stop()
            TPStop()
            setStatus(count < 0 ? "Touch framework unavailable" : "No trackpad with usable sensor dimensions")
            return
        }

        self.tap = tap
        self.filter = filter
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        updateFilter()
        tap.start()
        watchPermission()
        setStatus("On · \(count) \(count == 1 ? "trackpad" : "trackpads")")
        let surfaces = input.surfaceSummary()
        prefs.status = "\(status.title) · Sensor \(surfaces)"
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
        if let pane = prefs.permissionPane {
            guard wantsEnabled, AXIsProcessTrusted() else { return }
            if pane == "Privacy_Accessibility" || CGPreflightListenEventAccess() { start() }
            return
        }
        guard !AXIsProcessTrusted() else { return }
        wantsEnabled = false
        stop()
        setStatus("Accessibility was turned off · allow it, then enable again")
        record("Input filter stopped because Accessibility was revoked")
    }

    private func stop() {
        prefs.permissionPane = nil
        permissionCheck?.invalidate()
        permissionCheck = nil
        restart?.cancel()
        restart = nil
        tap?.stop()
        tap = nil
        filter = nil
        TPStop()
        input.reset()
        armed = false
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

    @objc private func appActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        frontApp = app?.bundleIdentifier ?? ""
        updateFilter()
    }

    /// Copies what the filter needs, so it never has to ask the main thread.
    private func updateFilter() {
        let training = prefs.learning != nil
        let layout = training ? prefs.current : prefs.layouts[frontApp] ?? prefs.layouts["Default"] ?? Layout()
        filter?.configure(.init(trigger: prefs.trigger, layout: layout, training: training,
                                diagnosing: diagnostics != nil))
    }

    private func apply(_ change: InputFilter.Change) {
        switch change {
        case let .pressed(layout, flags):
            armed = true
            activeLayout = layout
            resultTitle = ""
            cursorWasSampled = false
            maximumCursorDrift = 0
            record("Trigger flags=0x\(String(flags, radix: 16)) armed=true")
            scheduleRender()
        case let .released(events, flags, trial):
            armed = false
            perform(events)
            hidePanel()
            record("Trigger flags=0x\(String(flags, radix: 16)) armed=false")
            if let trial { record(summary(of: trial)) }
        case .interrupted:
            if armed { scheduleRender() }
        case .disabled(let reason):
            wantsEnabled = false
            stop()
            setStatus("Input filter disabled · enable to resume")
            record("Input filter disabled by macOS: \(reason)")
        }
    }

    private func summary(of trial: InputFilter.Trial) -> String {
        let counts = trial.counts
        let cursor = cursorWasSampled ? String(format: "%.2fpt", maximumCursorDrift) : "unobserved"
        return "Touch frames=\(counts.frames) oneFinger=\(counts.oneFinger) began=\(counts.began) edge=\(counts.rightEdge) edgeBegan=\(counts.rightEdgeBegan) ready=\(counts.ready) captured=\(counts.captured) filteredMoves=\(trial.filteredMoves) cursorDrift=\(cursor)"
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
            guard self.armed else { return }
            let (feedback, events) = self.input.snapshot()
            if !events.isEmpty { self.perform(events) }
            // The system controls own their displayed values, independent of finger travel.
            let live = feedback.edge != nil && SystemLevel(rawValue: feedback.title) != nil
            let gesture = self.input.reading()
            let reading = live ? nil : gesture
            if self.armed {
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
                var visible = feedback
                if visible.edge != nil || visible.button != nil || !visible.path.isEmpty { self.resultTitle = "" }
                if !self.resultTitle.isEmpty { visible.title = self.resultTitle }
                if self.displayedReading != reading || self.displayedFeedback != visible {
                    let full = self.prefs.feedback == "Full pad"
                    if self.prefs.feedback != "Hidden" && (full || !visible.title.isEmpty) {
                        self.panel.show(PadDisplay(layout:self.activeLayout,state:visible,reading:reading,full:full),
                                        nearPointer:self.prefs.nearPointer)
                    }
                    self.displayedFeedback = visible
                    self.displayedReading = reading
                }
                if anchor != nil || gesture?.captured == true || self.input.needsRender() { self.scheduleRender() }
            }
        }
        render = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func perform(_ events: [PadEvent]) {
        for event in events {
            switch event {
            case .run(let action):
                Actions.run(action)
            case let .slide(strip,ticks):
                Actions.slide(strip,ticks:ticks,haptics:prefs.haptics)
            case .stroke(let stroke):
                if let index = prefs.learning, prefs.current.drawings.indices.contains(index) {
                    prefs.current.drawings[index].samples.append(stroke)
                    let count = prefs.current.drawings[index].samples.count
                    resultTitle = "Learned \(count)/3"
                    if count >= 3 { prefs.learning = nil }
                } else if let match = activeLayout.drawings.min(by: { $0.distance(to:stroke) < $1.distance(to:stroke) }),
                          match.distance(to:stroke) < 0.16 {
                    resultTitle = match.name + " → " + match.action.label
                    Actions.run(match.action)
                } else { resultTitle = "Shape not recognized" }
            }
        }
    }

    private func hidePanel() {
        displayedFeedback = nil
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
