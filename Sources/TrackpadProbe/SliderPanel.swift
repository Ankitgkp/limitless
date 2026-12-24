import AppKit

@MainActor
final class SliderPanel {
    private let panel: NSPanel
    private let caption = NSTextField(labelWithString: "Right edge")
    private let value = NSTextField(labelWithString: "0%")
    private let progress = NSProgressIndicator()

    init() {
        let size = NSSize(width: 250, height: 102)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false

        let backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 18
        backdrop.layer?.masksToBounds = true
        panel.contentView = backdrop

        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.frame = NSRect(x: 18, y: 69, width: 214, height: 17)
        value.font = .monospacedDigitSystemFont(ofSize: 25, weight: .semibold)
        value.frame = NSRect(x: 18, y: 34, width: 214, height: 33)
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 100
        progress.controlSize = .small
        progress.frame = NSRect(x: 18, y: 16, width: 214, height: 8)
        [caption, value, progress].forEach { backdrop.addSubview($0) }
    }

    func show(_ reading: EdgeSlider.Reading) {
        caption.stringValue = reading.captured ? "Right edge · Sliding" : "Right edge · Ready"
        value.stringValue = "\(reading.value)%"
        progress.doubleValue = Double(reading.value)

        if !panel.isVisible {
            let pointer = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
                    ?? NSScreen.main else { return }
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 32))
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        panel.orderOut(nil)
    }
}
