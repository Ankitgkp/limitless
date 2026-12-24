import Foundation

@main
enum EdgeSliderChecks {
    private static let builtIn = TrackpadSurface(widthMillimeters: 124.8, heightMillimeters: 76.8)
    static func padChecks() {
        var pad = Layout()
        pad.buttons[0].width = 3
        precondition(pad.button(at: 0.55) == 0 && pad.button(at: 0.65) == 1)
        pad.bottom.mode = "Switch tabs"
        let input = SliderInput(cursorLocation: { .zero }, update: {})
        input.registerSurface(device: 1, width: 124.8, height: 76.8)
        input.configure(pad, training: false)
        input.setHeld(true)
        func touch(_ x: Float, _ y: Float, _ began: Bool = false, count: Int32 = 1) {
            input.frame(device: 1, contacts: count, finger: 1, x: x, y: y, began: began)
        }
        for (x, name) in [(Float(0.02), "Previous"), (Float(0.98), "Next")] {
            touch(x, 0.96, true)
            touch(0, 0, count: 0)
            let events = input.snapshot().1
            guard events.count == 1, case .run(let button) = events[0] else {
                fatalError("Top corner should trigger exactly one button")
            }
            precondition(button.name == name)
        }
        touch(0.5, 0.96, true)
        touch(0, 0, count: 0)
        guard case .run(let action) = input.snapshot().1.first else { fatalError("Missing button") }
        precondition(action.name == "Previous")
        touch(0.5, 0.96, true)
        touch(0, 0, count: 2)
        touch(0, 0, count: 0)
        precondition(input.snapshot().1.isEmpty)
        touch(0.04, 0.3, true)
        touch(0.04, 0.6)
        guard case .slide(let left, let steps) = input.snapshot().1.first else { fatalError("Left edge") }
        precondition(left.mode == "Brightness" && steps == 2)
        touch(0, 0, count: 0)
        touch(0.4, 0.04, true)
        touch(0.7, 0.04)
        guard case .slide(let bottom, _) = input.snapshot().1.first else { fatalError("Bottom edge") }
        precondition(bottom.mode == "Switch tabs")
        touch(0, 0, count: 0)
        pad.bottom.mode = "Seek"
        input.configure(pad, training: false)
        touch(0.4, 0.04, true)
        for (x, code) in [(Float(0.7), UInt16(37)), (Float(0.3), UInt16(38))] {
            touch(x, 0.04)
            guard case .slide(let strip, let ticks) = input.snapshot().1.first else { fatalError("Seek") }
            precondition(strip.mode == "Seek")
            precondition(YouTubeSeek.keyCode(title: "Video - YouTube", ticks: ticks) == code)
            precondition(YouTubeSeek.keyCode(title: "Music", ticks: ticks) == nil)
        }
        touch(0, 0, count: 0)
        pad.right.mode = "Off"
        input.configure(pad, training: false)
        touch(0.98, 0.5, true)
        precondition(!input.suppressMotion())
        let stroke = Drawing.normalize([.zero, CGPoint(x: 20,y: 20), CGPoint(x: 40,y: 0)])
        let shape = Drawing(samples: Array(repeating: stroke, count: 3))
        precondition(shape.distance(to: stroke) == 0)
        precondition(shape.distance(to: Drawing.normalize([.zero,CGPoint(x: 0,y: 20)])) > 0.16)
        pad.drawings = [shape]
        let data = try! JSONEncoder().encode(pad)
        let restored = try! JSONDecoder().decode(Layout.self, from: data)
        precondition(restored == pad)
    }

    static func main() {
        capturesOnlyAfterVerticalMovementAtRightEdge()
        centerTouchNeverBecomesSlider()
        secondFingerCancelsUntilAllFingersLift()
        secondTrackpadCancelsCapture()
        staleContactStopsFiltering()
        aTouchAlreadyDownDoesNotActivateWhenCommandIsPressed()
        scalesTravelAndNoiseToSensorHeight()
        var slider = capturedSlider()
        slider.setHeld(false)
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 2, surface: builtIn)
        slider.sensitivity = 0.25
        slider.setHeld(true)
        slider.frame(device: 1, contacts: 1, finger: 2, x: 0.96, y: 0.1, began: true, at: 3, surface: builtIn)
        precondition(slider.reading?.value == 65)
        slider.frame(device: 1, contacts: 1, finger: 2, x: 0.96, y: 0.5, began: false, at: 3.02, surface: builtIn)
        precondition(slider.reading?.value == 75)
        var held = capturedSlider()
        let finalValue = held.reading?.value
        held.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.04, surface: builtIn)
        precondition(!held.shouldSuppressMotion(at: 5))
        precondition(held.overlayReading?.value == finalValue && held.overlayReading?.captured == false)
        held.cancel()
        precondition(held.overlayReading?.value == finalValue)
        held.setHeld(false)
        precondition(held.overlayReading == nil)
        let point = CGPoint(x: -50, y: 240)
        let input = SliderInput(cursorLocation: { point }, update: {})
        input.registerSurface(device: 1, width: 124.8, height: 76.8)
        input.setHeld(true)
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.3, began: true)
        precondition(input.activeAnchor() == point)
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.8, began: false)
        precondition(input.activeAnchor() == point)
        input.frame(device: 1, contacts: 2, finger: 0, x: 0, y: 0, began: false)
        precondition(input.activeAnchor() == nil && input.reading() != nil)
        input.setHeld(false)
        precondition(input.activeAnchor() == nil && input.reading() == nil)
        restartKeepsTheValue()
        droppedFrameDoesNotEndSlide()
        liftEndsSlideAfterGracePeriod()
        newTouchDuringGracePeriodStartsOver()
        padChecks()
        droppedFrameDoesNotEndPadSlide()
        padSlideEndsAfterGracePeriod()
        shortSwipesAddUpToSteps()
        hiddenTopRowLeavesNoDeadZone()
        droppedFrameDoesNotSplitDrawing()
        liftedDrawingIsAlwaysDelivered()
        print("20 slider checks and pad routing, gesture and layout checks passed")
    }

    static func capturesOnlyAfterVerticalMovementAtRightEdge() {
        var slider = EdgeSlider()
        slider.setHeld(true)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.4, began: true, at: 1, surface: builtIn)
        precondition(slider.reading == .init(value: 50, captured: false))
        precondition(slider.shouldSuppressMotion(at: 1.01))

        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.7, began: false, at: 1.02, surface: builtIn)
        precondition(slider.reading == .init(value: 65, captured: true))
        precondition(slider.shouldSuppressMotion(at: 1.03))

        slider.setHeld(false)
        precondition(slider.reading == nil)
        precondition(!slider.shouldSuppressMotion(at: 1.04))
    }

    static func centerTouchNeverBecomesSlider() {
        var slider = EdgeSlider()
        slider.setHeld(true)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.5, y: 0.4, began: true, at: 1, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.7, began: false, at: 1.02, surface: builtIn)
        precondition(slider.reading == nil)
        precondition(!slider.shouldSuppressMotion(at: 1.03))
    }

    static func secondFingerCancelsUntilAllFingersLift() {
        var slider = capturedSlider()
        slider.frame(device: 1, contacts: 2, finger: 0, x: 0, y: 0, began: false, at: 1.04, surface: builtIn)
        precondition(!slider.shouldSuppressMotion(at: 1.05))

        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.8, began: false, at: 1.06, surface: builtIn)
        precondition(slider.reading == nil)
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.07, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 2, x: 0.95, y: 0.2, began: true, at: 1.08, surface: builtIn)
        precondition(slider.reading == .init(value: 65, captured: false))
    }

    static func secondTrackpadCancelsCapture() {
        var slider = capturedSlider()
        slider.frame(device: 2, contacts: 1, finger: 1, x: 0.98, y: 0.4, began: true, at: 1.04, surface: builtIn)
        precondition(slider.reading == nil)
        precondition(!slider.shouldSuppressMotion(at: 1.05))
    }

    static func staleContactStopsFiltering() {
        var slider = capturedSlider()
        precondition(!slider.shouldSuppressMotion(at: 1.2))
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.8, began: false, at: 1.21, surface: builtIn)
        precondition(slider.reading == nil)
    }

    static func aTouchAlreadyDownDoesNotActivateWhenCommandIsPressed() {
        var slider = EdgeSlider()
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.4, began: true, at: 1, surface: builtIn)
        slider.setHeld(true)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.7, began: false, at: 1.02, surface: builtIn)
        precondition(slider.reading == nil)
    }

    static func scalesTravelAndNoiseToSensorHeight() {
        let larger = TrackpadSurface(widthMillimeters: 160, heightMillimeters: 100)

        for surface in [builtIn, larger] {
            var slider = EdgeSlider()
            slider.setHeld(true)
            let start: Float = 0.5
            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: start, began: true, at: 1, surface: surface)
            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96,
                         y: start + 2.9 / surface.heightMillimeters, began: false, at: 1.01, surface: surface)
            precondition(slider.reading?.captured == false)
            precondition(slider.shouldSuppressMotion(at: 1.015))

            let capturedY = start + 3.2 / surface.heightMillimeters
            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: capturedY, began: false, at: 1.02, surface: surface)
            let captured = slider.reading
            precondition(captured?.captured == true)
            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96,
                         y: capturedY + 0.8 / surface.heightMillimeters, began: false, at: 1.03, surface: surface)
            precondition(slider.reading == captured)

            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 1, began: false, at: 1.04, surface: surface)
            precondition(slider.reading?.value == 75)
            slider.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0, began: false, at: 1.05, surface: surface)
            precondition(slider.reading?.value == 25)
        }
    }

    static func restartKeepsTheValue() {
        let input = SliderInput(cursorLocation: { nil }, update: {})
        func swipeUp() {
            input.registerSurface(device: 1, width: 124.8, height: 76.8)
            input.setHeld(true)
            input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.3, began: true)
        }
        swipeUp()
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.7, began: false)
        precondition(input.reading() == .init(value: 70, captured: true))

        input.reset()
        precondition(input.reading() == nil && input.activeAnchor() == nil && !input.suppressMotion())
        swipeUp()
        precondition(input.reading() == .init(value: 70, captured: false))
    }

    static func droppedFrameDoesNotEndSlide() {
        var slider = capturedSlider()
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.03, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.8, began: false, at: 1.04, surface: builtIn)
        precondition(slider.reading == .init(value: 70, captured: true))
    }

    static func liftEndsSlideAfterGracePeriod() {
        // Repeated empty frames must not extend the grace period.
        var slider = capturedSlider()
        for time in [1.03, 1.05, 1.07] {
            slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: time, surface: builtIn)
        }
        precondition(slider.shouldSuppressMotion(at: 1.07))
        precondition(!slider.shouldSuppressMotion(at: 1.09))
        precondition(slider.overlayReading == .init(value: 65, captured: false))

        slider = capturedSlider()
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.03, surface: builtIn)
        slider.setHeld(false)
        precondition(!slider.shouldSuppressMotion(at: 1.031))
    }

    static func newTouchDuringGracePeriodStartsOver() {
        var slider = capturedSlider()
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.03, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.2, began: true, at: 1.04, surface: builtIn)
        precondition(slider.reading == .init(value: 65, captured: false))

        slider = capturedSlider()
        slider.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false, at: 1.03, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.5, y: 0.2, began: true, at: 1.04, surface: builtIn)
        precondition(!slider.shouldSuppressMotion(at: 1.041))
    }

    static func droppedFrameDoesNotEndPadSlide() {
        let input = SliderInput(cursorLocation: { .zero }, update: {})
        input.registerSurface(device: 1, width: 124.8, height: 76.8)
        input.setHeld(true)
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.3, began: true)
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.5, began: false)
        input.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false)
        input.frame(device: 1, contacts: 1, finger: 1, x: 0.96, y: 0.7, began: false)
        precondition(input.reading() == .init(value: 70, captured: true))
    }

    static func padSlideEndsAfterGracePeriod() {
        func slide() -> PadRouter {
            var router = PadRouter()
            router.held = true
            router.route(device: 1, contacts: 1, id: 1, x: 0.96, y: 0.5, began: true, now: 1, surface: builtIn)
            router.route(device: 1, contacts: 0, id: 0, x: 0, y: 0, began: false, now: 1.01, surface: builtIn)
            return router
        }
        var router = slide()
        precondition(router.usingEdge)
        router.expire(1.07)
        precondition(!router.usingEdge)

        // A new touch in the grace period starts its own gesture.
        router = slide()
        router.route(device: 1, contacts: 1, id: 1, x: 0.5, y: 0.96, began: true, now: 1.02, surface: builtIn)
        precondition(!router.usingEdge && router.ownsPointer)
    }

    static func shortSwipesAddUpToSteps() {
        let input = SliderInput(cursorLocation: { .zero }, update: {})
        input.registerSurface(device: 1, width: 124.8, height: 76.8)
        func swipe(_ finger: Int32) -> Int {
            input.frame(device: 1, contacts: 1, finger: finger, x: 0.96, y: 0.4, began: true)
            input.frame(device: 1, contacts: 1, finger: finger, x: 0.96, y: 0.5, began: false)
            var steps = 0
            for case .slide(_, let ticks) in input.snapshot().1 { steps += ticks }
            input.frame(device: 1, contacts: 0, finger: 0, x: 0, y: 0, began: false)
            return steps
        }
        input.setHeld(true)
        // Five swipes of 5 points move the overlay by 25, which is four steps of 6.25.
        precondition((1...5).map { swipe($0) }.reduce(0, +) == 4)
        precondition(input.reading()?.value == 75)

        // Leftover movement does not outlive the trigger.
        precondition(swipe(6) == 0)
        input.setHeld(false)
        input.setHeld(true)
        precondition(swipe(7) == 0)
    }

    static func hiddenTopRowLeavesNoDeadZone() {
        var layout = Layout()
        layout.top = false
        layout.drawings = [Drawing()]
        func touch(_ x: Float) -> PadRouter {
            var router = PadRouter()
            router.layout = layout
            router.held = true
            router.route(device: 1, contacts: 1, id: 1, x: x, y: 0.96, began: true, now: 1, surface: builtIn)
            return router
        }
        precondition(touch(0.98).usingEdge && touch(0.98).edge == "Right")
        precondition(touch(0.02).usingEdge && touch(0.02).edge == "Left")
        precondition(touch(0.5).ownsPointer)
        layout.top = true
        precondition(touch(0.98).ownsPointer && !touch(0.98).usingEdge)
    }

    private static func drawingRouter() -> PadRouter {
        var router = PadRouter()
        router.training = true
        router.held = true
        router.route(device: 1, contacts: 1, id: 1, x: 0.3, y: 0.5, began: true, now: 1, surface: builtIn)
        router.route(device: 1, contacts: 1, id: 1, x: 0.5, y: 0.5, began: false, now: 1.01, surface: builtIn)
        router.route(device: 1, contacts: 0, id: 0, x: 0, y: 0, began: false, now: 1.02, surface: builtIn)
        return router
    }

    static func droppedFrameDoesNotSplitDrawing() {
        var router = drawingRouter()
        precondition(router.events.isEmpty)
        router.route(device: 1, contacts: 1, id: 1, x: 0.5, y: 0.8, began: false, now: 1.03, surface: builtIn)
        router.route(device: 1, contacts: 0, id: 0, x: 0, y: 0, began: false, now: 1.04, surface: builtIn)
        router.expire(1.1)
        guard router.events.count == 1, case .stroke(let stroke) = router.events[0] else { fatalError("One stroke") }
        // The corner drawn after the dropped frame is part of the same stroke.
        let whole = [CGPoint(x: 37.44, y: 38.4), CGPoint(x: 62.4, y: 38.4), CGPoint(x: 62.4, y: 61.44)]
        let expected = Drawing.normalize(whole)
        precondition(zip(stroke, expected).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.001 })
    }

    static func liftedDrawingIsAlwaysDelivered() {
        // The grace period ends.
        var router = drawingRouter()
        router.expire(1.08)
        precondition(router.events.count == 1 && !router.ownsPointer)
        // A new stroke starts first.
        router = drawingRouter()
        router.route(device: 1, contacts: 1, id: 2, x: 0.4, y: 0.4, began: true, now: 1.04, surface: builtIn)
        precondition(router.events.count == 1 && router.ownsPointer)
        // The trigger is released first.
        router = drawingRouter()
        router.release()
        precondition(router.events.count == 1 && !router.ownsPointer)
        // Releasing the trigger mid-stroke still discards it.
        router = PadRouter()
        router.training = true
        router.held = true
        router.route(device: 1, contacts: 1, id: 1, x: 0.3, y: 0.5, began: true, now: 1, surface: builtIn)
        router.route(device: 1, contacts: 1, id: 1, x: 0.6, y: 0.5, began: false, now: 1.01, surface: builtIn)
        router.release()
        precondition(router.events.isEmpty)
    }

    private static func capturedSlider() -> EdgeSlider {
        var slider = EdgeSlider()
        slider.setHeld(true)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.4, began: true, at: 1, surface: builtIn)
        slider.frame(device: 1, contacts: 1, finger: 1, x: 0.95, y: 0.7, began: false, at: 1.02, surface: builtIn)
        return slider
    }
}
