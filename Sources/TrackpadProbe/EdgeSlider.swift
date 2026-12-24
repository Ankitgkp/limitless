import Foundation
import CoreGraphics

struct TrackpadSurface {
    let widthMillimeters: Float
    let heightMillimeters: Float

    func distanceFromRightEdge(_ x: Float) -> Float {
        (1 - min(1, max(0, x))) * widthMillimeters
    }

    func heightAt(_ y: Float) -> Float {
        min(1, max(0, y)) * heightMillimeters
    }

}

struct EdgeSlider {
    static let edgeWidth: Float = 12
    private static let edgeExitWidth: Float = 18
    private static let captureTravel: Float = 3
    private static let displayTravel: Float = 1

    struct Reading: Equatable {
        let value: Int
        let captured: Bool
    }

    private enum Gesture {
        case idle
        case tracking(device: UInt, finger: Int, startHeight: Float)
        case captured(device: UInt, finger: Int)
        case cancelled
    }

    private var gesture = Gesture.idle
    private var touchingDevices = Set<UInt>()
    private var held = false
    private var lastFrame: TimeInterval = 0
    private(set) var reading: Reading?
    private var lastValue: Int?
    var overlayReading: Reading? {
        reading ?? lastValue.map { Reading(value: $0, captured: false) }
    }
    private var displayedHeight: Float?
    private var level: Float = 50
    var sensitivity: Float = 0.5
    private static let freshness: TimeInterval = 0.15
    // A slide outlives a few empty frames, so one dropped frame does not end it.
    private static let liftGrace: TimeInterval = 0.05
    private var liftedAt: TimeInterval?

    mutating func setHeld(_ held: Bool) {
        guard held != self.held else { return }
        self.held = held
        if !held { lastValue = nil }
        cancel()
    }

    mutating func cancel() {
        gesture = touchingDevices.isEmpty ? .idle : .cancelled
        reading = nil
        displayedHeight = nil
        liftedAt = nil
    }

    /// Forgets all touch state but keeps the level and sensitivity across a restart.
    mutating func reset() {
        touchingDevices.removeAll()
        setHeld(false)
        cancel()
    }

    mutating func expire(at now: TimeInterval) {
        if !touchingDevices.isEmpty && now - lastFrame >= Self.freshness {
            touchingDevices.removeAll()
            cancel()
        }
        if let liftedAt, now - liftedAt >= Self.liftGrace { cancel() }
    }

    mutating func frame(device: UInt, contacts: Int, finger: Int,
                        x: Float, y: Float, began: Bool, at now: TimeInterval, surface: TrackpadSurface) {
        expire(at: now)
        if contacts == 0 {
            touchingDevices.remove(device)
            if touchingDevices.isEmpty {
                if case .captured = gesture { liftedAt = liftedAt ?? now } else { cancel() }
            }
            return
        }
        // A new touch is never a continuation of the slide that just lifted.
        if liftedAt != nil && began { cancel() }
        liftedAt = nil

        touchingDevices.insert(device)
        lastFrame = now
        guard held, contacts == 1, touchingDevices.count == 1 else {
            cancel()
            return
        }

        let edgeDistance = surface.distanceFromRightEdge(x)
        let height = surface.heightAt(y)
        let captured: Bool
        switch gesture {
        case .idle:
            guard began && edgeDistance <= Self.edgeWidth else {
                cancel()
                return
            }
            gesture = .tracking(device: device, finger: finger, startHeight: height)
            displayedHeight = height
            captured = false
        case let .tracking(owner, id, startHeight):
            guard owner == device, id == finger, edgeDistance <= Self.edgeExitWidth else {
                cancel()
                return
            }
            captured = abs(height - startHeight) >= Self.captureTravel
            if captured { gesture = .captured(device: device, finger: finger) }
        case let .captured(owner, id):
            guard owner == device, id == finger, edgeDistance <= Self.edgeExitWidth else {
                cancel()
                return
            }
            captured = true
        case .cancelled:
            return
        }

        if captured, let previous = displayedHeight {
            let travel = height - previous
            if abs(travel) >= Self.displayTravel {
                let change = travel / surface.heightMillimeters * 100 * sensitivity
                level = min(100, max(0, level + change))
                displayedHeight = height
            }
        }
        reading = Reading(value: Int(level.rounded()), captured: captured)
        lastValue = reading?.value
    }

    mutating func shouldSuppressMotion(at now: TimeInterval) -> Bool {
        expire(at: now)
        // Reserve motion from edge touchdown, including the 3 mm activation distance.
        // Only the live contact owns motion. The retained overlay never does.
        return reading != nil
    }
}

final class SliderInput: @unchecked Sendable {
    struct Counts {
        var frames = 0
        var oneFinger = 0
        var began = 0
        var rightEdge = 0
        var rightEdgeBegan = 0
        var ready = 0
        var captured = 0
    }

    private let lock = NSLock()
    private var slider = EdgeSlider()
    private var surfaces: [UInt: TrackpadSurface] = [:]
    private var updateQueued = false
    private var counts: Counts?
    private var anchor: CGPoint?
    private let cursorLocation: @Sendable () -> CGPoint?
    private let update: @Sendable () -> Void

    init(cursorLocation: @escaping @Sendable () -> CGPoint? = { CGEvent(source: nil)?.location },
         update: @escaping @Sendable () -> Void) {
        self.cursorLocation = cursorLocation
        self.update = update
    }

    func setSensitivity(_ gain: Float) {
        lock.withLock { slider.sensitivity = gain }
    }

    func registerSurface(device: UInt, width: Float, height: Float) {
        lock.withLock {
            surfaces[device] = TrackpadSurface(widthMillimeters: width, heightMillimeters: height)
        }
    }

    func surfaceSummary() -> String {
        lock.withLock {
            surfaces.values.map {
                String(format: "%.2f × %.2f mm", Double($0.widthMillimeters), Double($0.heightMillimeters))
            }.sorted().joined(separator: ", ")
        }
    }

    func frame(device: UInt, contacts: Int32, finger: Int32, x: Float, y: Float, began: Bool) {
        let notify = lock.withLock {
            guard let surface = surfaces[device] else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            let previous = slider.reading
            slider.expire(at: now)
            let wasActive = slider.reading != nil
            slider.frame(device: device, contacts: Int(contacts), finger: Int(finger),
                         x: x, y: y, began: began, at: now, surface: surface)
            if !wasActive && slider.reading != nil {
                anchor = cursorLocation()
            } else if slider.reading == nil {
                anchor = nil
            }
            if counts != nil {
                counts?.frames += 1
                if contacts == 1 {
                    counts?.oneFinger += 1
                    if began { counts?.began += 1 }
                    if surface.distanceFromRightEdge(x) <= EdgeSlider.edgeWidth {
                        counts?.rightEdge += 1
                        if began { counts?.rightEdgeBegan += 1 }
                    }
                }
                if let reading = slider.reading {
                    if reading.captured { counts?.captured += 1 }
                    else { counts?.ready += 1 }
                }
            }
            guard previous != slider.reading, !updateQueued else { return false }
            updateQueued = true
            return true
        }
        if notify { update() }
    }

    func startTrial() {
        lock.withLock { counts = Counts() }
    }

    func endTrial() -> Counts? {
        lock.withLock {
            let result = counts
            counts = nil
            return result
        }
    }

    func setHeld(_ held: Bool) {
        lock.withLock {
            slider.setHeld(held)
            if !held { updateQueued = false }
        }
    }

    func cancel() {
        lock.withLock {
            slider.cancel()
            updateQueued = false
        }
    }

    func reset() {
        lock.withLock {
            slider.reset()
            anchor = nil
            updateQueued = false
            surfaces.removeAll()
        }
    }

    func activeAnchor() -> CGPoint? {
        lock.withLock {
            slider.expire(at: ProcessInfo.processInfo.systemUptime)
            return slider.reading == nil ? nil : anchor
        }
    }

    func suppressMotion() -> Bool {
        lock.withLock { slider.shouldSuppressMotion(at: ProcessInfo.processInfo.systemUptime) }
    }

    func reading() -> EdgeSlider.Reading? {
        lock.withLock {
            updateQueued = false
            slider.expire(at: ProcessInfo.processInfo.systemUptime)
            return slider.overlayReading
        }
    }
}
