import AppKit

@MainActor
enum Actions {
    nonisolated static let marker: Int64 = 0x54504144
    static let keys: [String: (UInt16, CGEventFlags)] = [
        "Copy": (8,.maskCommand), "Paste": (9,.maskCommand), "Cut": (7,.maskCommand),
        "Undo": (6,.maskCommand), "Redo": (6,[.maskCommand,.maskShift]), "Select all": (0,.maskCommand),
        "New tab": (17,.maskCommand), "Close tab": (13,.maskCommand), "Next tab": (48,.maskControl),
        "Previous tab": (48,[.maskControl,.maskShift]), "Back": (33,.maskCommand), "Forward": (30,.maskCommand),
        "Reload": (15,.maskCommand), "Minimize": (46,.maskCommand), "Full screen": (3,[.maskCommand,.maskControl]),
        "Last app": (48,.maskCommand), "Mission Control": (126,.maskControl), "App windows": (125,.maskControl),
        "Show desktop": (103,.maskSecondaryFn), "Spotlight": (49,.maskCommand),
        "Screenshot": (21,[.maskCommand,.maskShift]), "Screenshot tools": (23,[.maskCommand,.maskShift]),
        "Lock screen": (12,[.maskControl,.maskCommand]), "New folder": (45,[.maskShift,.maskCommand]),
        "New note": (45,.maskCommand), "Find": (3,.maskCommand), "Quick Look": (49,[]),
        "Checklist": (37,[.maskCommand,.maskShift]), "Title": (18,[.maskCommand,.maskAlternate]),
        "Heading": (19,[.maskCommand,.maskAlternate]), "Body": (21,[.maskCommand,.maskAlternate]),
        "Zoom in": (24,.maskCommand), "Zoom out": (27,.maskCommand),
        "Desktop left": (123,.maskControl), "Desktop right": (124,.maskControl)
    ]
    static let media = ["Previous":18,"Play / pause":16,"Next":17,"Mute":7,"Volume up":0,"Volume down":1,
                        "Brighter":2,"Dimmer":3,"Keyboard brighter":21,"Keyboard dimmer":22,
                        "Fast forward":19,"Rewind":20]
    static let custom = ["Keyboard shortcut","Type text","Open app","Open file","Open folder","Open link","Run Shortcut"]
    static var names: [String] { ["Off"] + media.keys.sorted() + keys.keys.sorted() + ["Sleep display"] + custom }

    static func post(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: marker)
        event?.post(tap: .cgSessionEventTap)
    }

    static func key(_ code: UInt16, _ flags: CGEventFlags, text: String = "") {
        for pressed in [true,false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: pressed)
            event?.flags = flags
            if !text.isEmpty {
                let units = Array(text.utf16)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            post(event)
        }
    }

    static func run(_ command: Command) {
        let argument = command.argument
        if let (code,flags) = keys[command.name] { key(code,flags); return }
        if let code = media[command.name] {
            for state in [0xA00,0xB00] {
                let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                    modifierFlags: .init(rawValue: UInt(state)), timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: 0, context: nil, subtype: 8, data1: (code << 16) | state, data2: -1)
                post(event?.cgEvent)
            }
            return
        }
        switch command.name {
        case "Type text":
            for scalar in argument.unicodeScalars { key(0, [], text: String(scalar)) }
        case "Keyboard shortcut":
            if let code = command.key { key(code, CGEventFlags(rawValue: command.flags)) }
        case "Open file","Open folder","Open app":
            guard !argument.isEmpty, NSWorkspace.shared.open(URL(fileURLWithPath: argument)) else { NSSound.beep(); return }
        case "Open link":
            guard let url = URL(string: argument), url.scheme != nil, NSWorkspace.shared.open(url) else { NSSound.beep(); return }
        case "Run Shortcut","Sleep display":
            let process = Process()
            let sleep = command.name == "Sleep display"
            process.executableURL = URL(fileURLWithPath: sleep ? "/usr/bin/pmset" : "/usr/bin/shortcuts")
            process.arguments = sleep ? ["displaysleepnow"] : ["run",argument]
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { NSSound.beep() }
        default: break
        }
    }

    private static func handleYouTubeSeek(_ ticks: Int) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            // The timeout covers one element only, and a slow reply here delays all input.
            AXUIElementSetMessagingTimeout(element, 0.05)
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, name as CFString, &value)
            return value
        }
        guard let window = attribute(target, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID(),
              let title = attribute(window as! AXUIElement, kAXTitleAttribute) as? String,
              let code = YouTubeSeek.keyCode(title: title, ticks: ticks) else { return false }
        if let focus = attribute(target, kAXFocusedUIElementAttribute),
           CFGetTypeID(focus) == AXUIElementGetTypeID(),
           let role = attribute(focus as! AXUIElement, kAXRoleAttribute) as? String,
           ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) { return true }
        guard app.isActive else { return true }
        for _ in 0..<abs(ticks) { key(code, []) }
        return true
    }

    static func slide(_ strip: Strip, ticks: Int, haptics: Bool) {
        let increasing = ticks > 0
        if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        if strip.mode == "Scroll" {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: Int32(ticks * 28), wheel2: 0, wheel3: 0)
            event?.flags = []
            post(event)
            return
        }
        if strip.mode == "Seek", handleYouTubeSeek(ticks) { return }
        let pairs = ["Volume":("Volume down","Volume up"),"Brightness":("Dimmer","Brighter"),
                     "Keyboard brightness":("Keyboard dimmer","Keyboard brighter"),"Zoom":("Zoom out","Zoom in"),
                     "Switch tabs":("Previous tab","Next tab"),"Switch desktops":("Desktop left","Desktop right"),
                     "Undo / redo":("Undo","Redo"),"Seek":("Rewind","Fast forward")]
        for _ in 0..<abs(ticks) {
            if let pair = pairs[strip.mode] { run(Command(increasing ? pair.1 : pair.0)) }
            else if strip.mode == "Custom pair" { run(increasing ? strip.up : strip.down) }
            else if strip.mode == "Switch apps" {
                key(48, increasing ? .maskCommand : [.maskCommand,.maskShift])
            }
        }
    }
}
