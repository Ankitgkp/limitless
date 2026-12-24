import SwiftUI

private struct LiveLevel: View {
    let source: SystemLevel
    @State private var percent: Int?

    var body: some View {
        HStack {
            ProgressView(value: Double(percent ?? 0), total: 100)
                .opacity(percent == nil ? 0 : 1)
            Text(percent.map { "\($0)%" } ?? "—")
                .monospacedDigit().frame(width: 50, alignment: .trailing)
        }
        .task(id: source) {
            while !Task.isCancelled {
                let value = await source.read()
                guard !Task.isCancelled else { return }
                if percent != value { percent = value }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
        }
    }
}

struct PadDisplay: View {
    let layout: Layout
    let state: PadFeedback
    let reading: EdgeSlider.Reading?
    let full: Bool

    var body: some View {
        VStack(spacing: 8) {
            if full && layout.top {
                GeometryReader { box in
                    HStack(spacing: 4) {
                        ForEach(layout.buttons.indices,id: \.self) { index in
                            Text(layout.buttons[index].action.label)
                                .font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.65)
                                .frame(width:(box.size.width - CGFloat(layout.buttons.count-1)*4) * layout.fractions[index],height:46)
                                .background(state.button == index ? Color.blue : Color.white.opacity(0.12),in:.rect(cornerRadius:9))
                        }
                    }
                }.frame(height:46)
            }
            if full || !state.path.isEmpty {
                HStack {
                    if full { side(layout.left.mode, active: state.edge == "Left") }
                    Canvas { context,size in
                        var line = Path()
                        for (index, point) in state.path.enumerated() {
                            let scaled = CGPoint(x:point.x*size.width,y:point.y*size.height)
                            if index == 0 { line.move(to:scaled) } else { line.addLine(to:scaled) }
                        }
                        context.stroke(line,with:.color(.cyan),lineWidth:3)
                    }.frame(height: full ? 174 : 90)
                     .background(.black.opacity(0.18),in:.rect(cornerRadius:12))
                    if full { side(layout.right.mode,active: state.edge == "Right") }
                }
            }
            if full && layout.bottom.mode != "Off" {
                Text(layout.bottom.mode).font(.caption).frame(maxWidth:.infinity).padding(5)
                    .background(state.edge == "Bottom" ? Color.blue : Color.white.opacity(0.12),in:.capsule)
            }
            if !state.title.isEmpty {
                HStack {
                    Text(state.title).font(.headline).lineLimit(1)
                    if state.edge != nil, let source = SystemLevel(rawValue: state.title) {
                        LiveLevel(source: source)
                    } else if let reading, state.edge != nil {
                        ProgressView(value:Double(reading.value),total:100)
                        Text("\(reading.value)%").monospacedDigit()
                    }
                }
            }
        }.padding(14).frame(width:full ? 490 : 280)
            .foregroundStyle(.white).background(Color.black.opacity(0.86),in:.rect(cornerRadius:18))
    }

    @ViewBuilder func side(_ title: String, active: Bool) -> some View {
        if title != "Off" {
            Text(title).font(.caption).fixedSize().rotationEffect(.degrees(-90)).frame(width:36,height:174)
                .background(active ? Color.blue : Color.white.opacity(0.12),in:.rect(cornerRadius:10))
        }
    }
}

@MainActor
final class SliderPanel {
    private let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
    init() {
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
    }

    func show(_ display: PadDisplay, nearPointer: Bool) {
        let host = NSHostingView(rootView:display)
        let size = host.fittingSize
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let frame = screen.visibleFrame
        let x = nearPointer ? pointer.x+18 : frame.midX-size.width/2
        let y = nearPointer ? pointer.y-size.height-18 : frame.minY+32
        panel.contentView = host
        panel.setFrame(NSRect(x:max(frame.minX,min(x,frame.maxX-size.width)),
                              y:max(frame.minY,min(y,frame.maxY-size.height)),width:size.width,height:size.height),display:true)
        panel.orderFrontRegardless()
    }
    func hide() {
        panel.orderOut(nil)
        panel.contentView = nil // Release the hosting view and cancel live level updates.
    }
}
