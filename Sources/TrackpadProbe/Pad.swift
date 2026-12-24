import Foundation

struct Command: Codable, Equatable {
    var name: String
    var argument = ""
    var key: UInt16?
    var flags: UInt64 = 0
    var label: String {
        if name == "Keyboard shortcut" && !argument.isEmpty { return argument }
        return name
    }

    init(_ name: String, _ argument: String = "") {
        self.name = name
        self.argument = argument
    }
}

enum YouTubeSeek {
    static func keyCode(title: String, ticks: Int) -> UInt16? {
        let title = title.lowercased()
        guard ticks != 0, title == "youtube" || title.hasSuffix(" - youtube")
            || title.contains(" - youtube — ") || title.contains(" - youtube - ") else { return nil }
        return ticks > 0 ? 37 : 38 // L and J
    }
}

struct Strip: Codable, Equatable {
    static let modes = ["Off", "Volume", "Brightness", "Keyboard brightness", "Scroll", "Zoom",
                        "Switch apps", "Switch tabs", "Switch desktops", "Undo / redo", "Seek", "Custom pair"]
    var mode: String
    var down = Command("Back")
    var up = Command("Forward")
}

struct PadButton: Codable, Equatable {
    var action: Command
    var width = 1
}

struct Drawing: Codable, Equatable {
    var name = "New shape"
    var action = Command("Mission Control")
    var samples: [[CGPoint]] = []

    // Resample by path length so speed and drawing size do not affect matching.
    static func normalize(_ path: [CGPoint]) -> [CGPoint] {
        guard let first = path.first else { return [] }
        var lengths: [CGFloat] = [0]
        for (a,b) in zip(path, path.dropFirst()) {
            lengths.append(lengths.last! + hypot(b.x-a.x, b.y-a.y))
        }
        guard let length = lengths.last, length >= 10 else { return [] }
        var result = [first]
        var index = 1
        for step in 1..<48 {
            let target = length * CGFloat(step) / 47
            while index < path.count - 1 && lengths[index] < target { index += 1 }
            let a = path[index-1], b = path[index]
            let fraction = (target - lengths[index-1]) / max(0.00001, lengths[index] - lengths[index-1])
            result.append(CGPoint(x: a.x + (b.x-a.x)*fraction, y: a.y + (b.y-a.y)*fraction))
        }
        let bounds = result.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let scale = max(bounds.width, bounds.height)
        guard scale >= 6 else { return [] }
        return result.map { CGPoint(x: ($0.x-bounds.midX)/scale, y: ($0.y-bounds.midY)/scale) }
    }

    func distance(to stroke: [CGPoint]) -> CGFloat {
        guard samples.count == 3, stroke.count == 48 else { return .infinity }
        return samples.map { sample in
            guard sample.count == stroke.count else { return CGFloat.infinity }
            var total: CGFloat = 0
            for (a,b) in zip(sample, stroke) { total += hypot(a.x-b.x, a.y-b.y) }
            return total / 48
        }.sorted()[1]
    }
}

struct Layout: Codable, Equatable {
    var version = 1
    var buttons = ["Previous", "Play / pause", "Next"].map { PadButton(action: Command($0)) }
    var top = true
    var left = Strip(mode: "Brightness")
    var right = Strip(mode: "Volume")
    var bottom = Strip(mode: "Off")
    var draw = true
    var drawings: [Drawing] = []

    var fractions: [Double] {
        let weights = buttons.map { buttons.count <= 3 ? Double($0.width) : 1 }
        let sum = weights.reduce(0,+)
        return weights.map { $0 / sum }
    }

    func button(at x: Double) -> Int {
        var end = 0.0
        for (index, fraction) in fractions.enumerated() {
            end += fraction
            if x < end { return index }
        }
        return buttons.count - 1
    }

    static let presets = ["Media", "System", "Browsing", "Finder", "Notes"]
    static func preset(_ name: String) -> Layout {
        var pad = Layout()
        let titles: [String]
        switch name {
        case "System": titles = ["Mission Control","Show desktop","Spotlight","Screenshot"]
        case "Browsing": titles = ["Back","Forward","New tab","Reload","Close tab"]
        case "Finder": titles = ["Back","Forward","New folder","Copy","Paste","Quick Look"]
        case "Notes": titles = ["New note","Checklist","Title","Heading","Body","Find"]
        default: return pad
        }
        if name != "System" {
            pad.left.mode = "Undo / redo"
            pad.right.mode = "Scroll"
        }
        pad.buttons = titles.map { PadButton(action: Command($0)) }
        return pad
    }
}

struct PadFeedback: Equatable {
    var title = ""
    var button: Int?
    var path: [CGPoint] = []
    var edge: String?
}

enum PadEvent {
    case run(Command)
    case slide(Strip, Int)
    case stroke([CGPoint])
}

struct PadRouter {
    var layout = Layout()
    var training = false
    var feedback = PadFeedback()
    var events: [PadEvent] = []
    var held = false
    private var owner: UInt?
    private var finger = 0
    private var start = CGPoint.zero
    private var path: [CGPoint] = []
    private var deadline: TimeInterval = 0
    private var blocked = false
    private var devices = Set<UInt>()
    private(set) var edge = "Right"
    private var activeButton: Int?
    private var drawing = false
    private var lastTime: TimeInterval = 0
    private var pendingTapUntil: TimeInterval = 0
    private var liftedAt: TimeInterval?
    private var clicked = false

    mutating func consumeButtonClick() -> Bool {
        guard held else { return false }
        if activeButton != nil {
            clicked = true
            return true
        }
        defer { pendingTapUntil = 0 }
        return ProcessInfo.processInfo.systemUptime < pendingTapUntil
    }
    var ownsPointer: Bool { activeButton != nil || drawing }

    mutating func cancel() {
        blocked = !devices.isEmpty
        activeButton = nil
        drawing = false
        path.removeAll()
        owner = nil
        liftedAt = nil
        feedback.button = nil
        feedback.path = []
    }

    mutating func expire(_ now: TimeInterval) {
        if now - lastTime >= 0.15 && !devices.isEmpty {
            devices.removeAll()
            cancel()
        }
        if let liftedAt, now - liftedAt >= EdgeSlider.liftGrace { finish() }
    }

    /// Ends the gesture after a lift and delivers a completed drawing.
    private mutating func finish() {
        if drawing {
            let stroke = Drawing.normalize(path)
            if !stroke.isEmpty { events.append(.stroke(stroke)) }
        }
        cancel()
    }

    /// The trigger was released. A drawing counts only if the finger had already lifted.
    mutating func release() {
        held = false
        if liftedAt != nil { finish() } else { cancel() }
    }

    mutating func route(device: UInt, contacts: Int, id: Int, x: Float, y: Float,
                        began: Bool, now: TimeInterval, surface: TrackpadSurface) {
        expire(now)
        if contacts == 0 {
            devices.remove(device)
            guard devices.isEmpty else { return }
            // Match EdgeSlider: one dropped frame must not end a slide or a drawing.
            if owner == device && activeButton == nil {
                liftedAt = liftedAt ?? now
                return
            }
            if owner == device, let index = activeButton, now <= deadline {
                events.append(.run(layout.buttons[index].action))
                if !clicked { pendingTapUntil = now + 0.08 }
            }
            cancel()
            return
        }
        if liftedAt != nil && began { finish() }
        liftedAt = nil
        lastTime = now
        devices.insert(device)
        guard held, contacts == 1, devices.count == 1, !blocked else {
            cancel()
            return
        }
        let point = CGPoint(x: CGFloat(x * surface.widthMillimeters), y: CGFloat(surface.heightAt(y)))
        if began && owner == nil {
            pendingTapUntil = 0
            clicked = false
            owner = device
            finger = id
            start = point
            feedback = PadFeedback()
            if training {
                drawing = true
            } else if layout.top && surface.heightMillimeters - Float(point.y) <= 12 {
                let index = layout.button(at: Double(x))
                activeButton = index
                deadline = now + 0.65
                feedback = PadFeedback(title: layout.buttons[index].action.label, button: index)
            } else if surface.distanceFromRightEdge(x) <= EdgeSlider.edgeWidth {
                edge = "Right"
            } else if Float(point.x) <= EdgeSlider.edgeWidth {
                edge = "Left"
            } else if point.y <= 12 && layout.bottom.mode != "Off" {
                edge = "Bottom"
            } else if layout.draw && !layout.drawings.isEmpty {
                drawing = true
            } else {
                cancel()
                return
            }
            if !ownsPointer {
                guard strip.mode != "Off" else { cancel(); return }
                feedback = PadFeedback(title: strip.mode, edge: edge)
            }
        }
        guard owner == device, finger == id else { cancel(); return }
        if activeButton != nil && hypot(point.x-start.x, point.y-start.y) > 5 { cancel() }
        if drawing {
            if let last = path.last, hypot(point.x-last.x, point.y-last.y) < 0.6 { return }
            guard path.count < 512 else { cancel(); return }
            path.append(point)
            feedback.title = training ? "Learning" : "Drawing"
            feedback.path.append(CGPoint(x: CGFloat(x), y: 1-CGFloat(y)))
        }
    }

    var strip: Strip {
        switch edge {
        case "Left": layout.left
        case "Bottom": layout.bottom
        default: layout.right
        }
    }

    var usingEdge: Bool { owner != nil && !ownsPointer }
}
