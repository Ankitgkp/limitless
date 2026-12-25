import CoreGraphics
import Foundation

/// Runs the system event tap on its own thread, so slow work on the main thread can't delay input.
final class EventTap: @unchecked Sendable {
    private let filter: InputFilter // The callback's context, so it must outlive the tap.
    private let port: CFMachPort
    private let source: CFRunLoopSource
    private var runLoop: CFRunLoop? // Written by the tap's thread before `ready` is signalled.
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)

    /// Fails if macOS refuses the tap. It stays off until `start`.
    init?(filter: InputFilter) {
        let types: [CGEventType] = [.flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask, callback: Self.receive,
                                           userInfo: Unmanaged.passUnretained(filter).toOpaque()) else { return nil }
        // A new tap is on, and nothing answers it yet.
        CGEvent.tapEnable(tap: port, enable: false)
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        self.filter = filter
        self.port = port
        self.source = source
    }

    func start() {
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            ready.signal()
            CFRunLoopRun()
            finished.signal()
        }
        thread.name = "Event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        CGEvent.tapEnable(tap: port, enable: true)
    }

    /// Returns once the last event has been handled. Never call it from the tap's own thread.
    func stop() {
        CGEvent.tapEnable(tap: port, enable: false)
        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            CFRunLoopWakeUp(runLoop)
            finished.wait()
            self.runLoop = nil
        }
        CFMachPortInvalidate(port)
    }

    private static let receive: CGEventTapCallBack = { _, type, event, context in
        let pass = Unmanaged.passUnretained(event)
        guard let context else { return pass }
        let filter = Unmanaged<InputFilter>.fromOpaque(context).takeUnretainedValue()
        let input: InputFilter.Event
        switch type {
        case .flagsChanged: input = .flags(event.flags.rawValue)
        case .mouseMoved: input = .moved
        case .leftMouseDown: input = .leftDown
        case .leftMouseDragged: input = .leftDragged
        case .leftMouseUp: input = .leftUp
        case .rightMouseDown, .otherMouseDown: input = .otherDown
        case .scrollWheel:
            // Scrolling that this app sends must not cancel the slide that caused it.
            if event.getIntegerValueField(.eventSourceUserData) == Actions.marker { return pass }
            input = .scroll(isMomentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0)
        case .tapDisabledByTimeout, .tapDisabledByUserInput: input = .disabled(reason: type.rawValue)
        default: return pass
        }
        return filter.handle(input) ? nil : pass
    }
}
