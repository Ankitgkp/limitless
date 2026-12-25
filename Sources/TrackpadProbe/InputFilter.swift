import Foundation

/// Decides what happens to each keyboard and mouse event while the trigger is held.
///
/// It runs on the event tap's thread and never waits for the main thread, because macOS holds
/// every event until the tap answers. Settings are copied in ahead of time with `configure`,
/// and anything that needs the main thread is reported through `notify`.
final class InputFilter: @unchecked Sendable {
    struct Config {
        var trigger: UInt64 = 16
        var layout = Layout()
        var training = false
        var diagnosing = false
    }

    enum Event {
        case flags(UInt64)
        case moved, leftDown, leftDragged, leftUp, otherDown
        case scroll(isMomentum: Bool)
        case disabled(reason: UInt32)
    }

    struct Trial {
        var counts: SliderInput.Counts
        var filteredMoves: Int
    }

    enum Change {
        case pressed(Layout, flags: UInt64)
        case released([PadEvent], flags: UInt64, trial: Trial?)
        case interrupted
        case disabled(reason: UInt32)
    }

    private let input: SliderInput
    private let notify: @Sendable (InputFilter, Change) -> Void

    // Guards everything below. The input's own lock is only ever taken after this one.
    private let lock = NSLock()
    private var config = Config()
    private var armed = false
    private var consumedClick = false
    private var filteredMoves = 0

    init(input: SliderInput, notify: @escaping @Sendable (InputFilter, Change) -> Void) {
        self.input = input
        self.notify = notify
    }

    /// Takes effect the next time the trigger is pressed.
    func configure(_ config: Config) {
        lock.withLock { self.config = config }
    }

    /// Returns true if the event must not reach other apps.
    func handle(_ event: Event) -> Bool {
        let (suppress, change) = lock.withLock { decide(event) }
        if let change { notify(self, change) }
        return suppress
    }

    private func decide(_ event: Event) -> (Bool, Change?) {
        switch event {
        case .flags(let flags):
            let held = flags & config.trigger == config.trigger
            guard held != armed else { return (false, nil) }
            armed = held
            if held {
                input.configure(config.layout, training: config.training)
                input.setHeld(true)
                filteredMoves = 0
                if config.diagnosing { input.startTrial() }
                return (false, .pressed(config.layout, flags: flags))
            }
            input.setHeld(false)
            let trial = input.endTrial().map { Trial(counts: $0, filteredMoves: filteredMoves) }
            return (false, .released(input.snapshot().1, flags: flags, trial: trial))
        case .moved:
            let suppress = input.suppressMotion()
            if suppress { filteredMoves += 1 }
            return (suppress, nil)
        case .leftUp:
            defer { consumedClick = false }
            return (consumedClick, nil)
        case .leftDragged:
            return (consumedClick, nil)
        case .leftDown:
            if input.consumeButtonClick() {
                consumedClick = true
                return (true, nil)
            }
            return interrupt()
        case .otherDown:
            return interrupt()
        case .scroll(let isMomentum):
            return isMomentum ? (false, nil) : interrupt()
        case .disabled(let reason):
            armed = false
            input.reset()
            return (false, .disabled(reason: reason))
        }
    }

    private func interrupt() -> (Bool, Change?) {
        input.cancel()
        return (false, armed ? .interrupted : nil)
    }
}
