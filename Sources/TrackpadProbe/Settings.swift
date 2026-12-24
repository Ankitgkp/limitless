import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Preferences: ObservableObject {
    static let modifiers: [(String, UInt64)] = [
        ("Left ⌘",8),("Right ⌘",16),("Left ⌥",32),("Right ⌥",64),
        ("Left ⌃",1),("Right ⌃",8192),("Left ⇧",2),("Right ⇧",4),("Fn",1 << 23)
    ]
    @Published var layouts: [String:Layout] {
        didSet {
            if let data = try? JSONEncoder().encode(layouts) { UserDefaults.standard.set(data, forKey: "padsV1") }
        }
    }
    @Published var selected = "Default" { didSet { learning = nil } }
    @Published var learning: Int?
    @Published var message = ""
    @Published var status = "Off"
    @Published var permissionPane: String?
    @Published var trigger: UInt64 = UInt64(UserDefaults.standard.integer(forKey: "padKeys")) {
        didSet { UserDefaults.standard.set(Int(trigger), forKey: "padKeys") }
    }
    @Published var feedback = UserDefaults.standard.string(forKey: "padHUD") ?? "Compact" {
        didSet { UserDefaults.standard.set(feedback, forKey: "padHUD") }
    }
    @Published var nearPointer = UserDefaults.standard.bool(forKey: "nearPointer") {
        didSet { UserDefaults.standard.set(nearPointer, forKey: "nearPointer") }
    }
    @Published var haptics = UserDefaults.standard.bool(forKey: "padHaptics") {
        didSet { UserDefaults.standard.set(haptics, forKey: "padHaptics") }
    }
    init() {
        let data = UserDefaults.standard.data(forKey: "padsV1") ?? Data()
        layouts = (try? JSONDecoder().decode([String:Layout].self, from: data)) ?? ["Default":Layout()]
        if trigger == 0 { trigger = 16 }
    }

    var current: Layout {
        get { layouts[selected] ?? Layout() }
        set { layouts[selected] = newValue }
    }

    func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if layouts[id] == nil { layouts[id] = layouts["Default"] ?? Layout() }
        selected = id
    }

    func transfer(importing: Bool) {
        let panel: NSSavePanel = importing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Trackpad layout.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if importing {
                let data = try Data(contentsOf: url)
                let pad = try JSONDecoder().decode(Layout.self, from: data)
                guard pad.version == 1, (1...8).contains(pad.buttons.count),
                      pad.buttons.allSatisfy({ (1...5).contains($0.width) }),
                      [pad.left,pad.bottom,pad.right].allSatisfy({ Strip.modes.contains($0.mode) }),
                      pad.drawings.allSatisfy({ $0.samples.count <= 3 && $0.samples.allSatisfy { $0.count == 48 } })
                else { throw CocoaError(.fileReadCorruptFile) }
                learning = nil
                current = pad
            } else {
                try JSONEncoder().encode(current).write(to: url, options: .atomic)
            }
            message = importing ? "Layout imported" : "Layout exported"
        } catch { message = error.localizedDescription }
    }
}

struct ShortcutField: NSViewRepresentable {
    @Binding var command: Command
    final class Recorder: NSTextField {
        var save: ((NSEvent) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            stringValue = "Press shortcut…"
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }
            keyDown(with: event)
            return true
        }
        override func keyDown(with event: NSEvent) {
            save?(event)
            window?.makeFirstResponder(nil)
        }
    }
    func makeNSView(context: Context) -> Recorder {
        let view = Recorder()
        view.isEditable = false
        return view
    }
    func updateNSView(_ view: Recorder, context: Context) {
        view.stringValue = command.argument.isEmpty ? "Click to record" : command.argument
        view.save = { event in
            let flags = event.modifierFlags.intersection([.command,.control,.shift,.option,.function])
            let symbols = [(NSEvent.ModifierFlags.command,"⌘"),(.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.function,"fn ")]
            let prefix = symbols.filter { flags.contains($0.0) }.map { $0.1 }.joined()
            var action = Command("Keyboard shortcut",prefix + (event.charactersIgnoringModifiers ?? "").uppercased())
            action.flags = UInt64(flags.rawValue)
            action.key = event.keyCode
            command = action
        }
    }
}

struct CommandEditor: View {
    @Binding var command: Command
    var body: some View {
        Picker("Action", selection: Binding(get: { command.name }, set: { command = Command($0) })) {
            ForEach(Actions.names, id: \.self) { Text($0) }
        }.labelsHidden().frame(width: 165)
        if command.name == "Keyboard shortcut" {
            ShortcutField(command: $command).frame(width: 132,height: 22)
        } else if Actions.custom.contains(command.name) {
            TextField(command.name == "Run Shortcut" ? "Shortcut name" : "Text, URL or path", text: $command.argument)
                .textFieldStyle(.roundedBorder)
            if ["Open app","Open file","Open folder"].contains(command.name) {
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = command.name == "Open folder"
                    panel.canChooseFiles = !panel.canChooseDirectories
                    if command.name == "Open app" { panel.allowedContentTypes = [.application] }
                    if panel.runModal() == .OK, let path = panel.url?.path { command.argument = path }
                }
            }
        }
    }
}

struct StripEditor: View {
    let label: String
    @Binding var strip: Strip
    var body: some View {
        Picker(label, selection: $strip.mode) {
            ForEach(Strip.modes,id: \.self) { Text($0) }
        }
        if strip.mode == "Custom pair" {
            HStack { Text("Decrease"); CommandEditor(command: $strip.down) }
            HStack { Text("Increase"); CommandEditor(command: $strip.up) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    var enable: () -> Void
    var disable: () -> Void
    var gainChanged: (Int) -> Void
    @AppStorage("sliderGainIndex") var gain = 1
    private enum Region: Hashable {
        case button(Int), left, right, bottom, center, options
    }
    @State private var selection: Region?
    @State private var hover: Region?

    private var triggerLabel: String {
        Preferences.modifiers.filter { prefs.trigger & $0.1 != 0 }.map { $0.0 }.joined(separator: " + ")
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                Picker("Layout", selection: $prefs.selected) {
                    ForEach(prefs.layouts.keys.sorted(), id: \.self) { Text($0 == "Default" ? "All apps" : $0) }
                }.labelsHidden().frame(width: 190)
                Button("Add app…", action: prefs.addApp)
                Menu("Presets") {
                    ForEach(Layout.presets, id: \.self) { name in
                        Button(name) { prefs.learning = nil; prefs.current = Layout.preset(name) }
                    }
                }.fixedSize()
                Menu {
                    Button("Import JSON…") { prefs.transfer(importing: true) }
                    Button("Export JSON…") { prefs.transfer(importing: false) }
                    if prefs.selected != "Default" {
                        Button("Remove override") {
                            let id = prefs.selected
                            prefs.selected = "Default"
                            prefs.layouts.removeValue(forKey: id)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().help("Layout options")
                Spacer()
                Button { selection = .options } label: {
                    Label(triggerLabel, systemImage: "keyboard").lineLimit(1)
                }.help("Activation and feedback")
                Button { selection = .options } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Activation and feedback")
            }
            trackpad
            HStack(spacing: 9) {
                let running = prefs.status.hasPrefix("On")
                Circle().fill(running ? Color.green : .secondary).frame(width: 8,height: 8)
                Text(prefs.status).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if let index = prefs.learning, prefs.current.drawings.indices.contains(index) {
                    Text("Training · \(prefs.current.drawings[index].samples.count)/3")
                    Button("Stop") { prefs.learning = nil }
                } else if !prefs.message.isEmpty {
                    Button(prefs.message) { prefs.message = "" }.buttonStyle(.plain).lineLimit(1)
                }
                if let pane = prefs.permissionPane {
                    Button("Show app") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.help("Drag this build into the permission list if the existing entry is outdated.")
                    Button("Cancel", action: disable)
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button(running ? "Disable" : "Enable", action: running ? disable : enable)
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 760, minHeight: 570)
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            if let selection { editor(selection) }
        }
    }

    private var trackpad: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 28
            let height = geometry.size.height - 28
            let rail = width * 0.096
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(prefs.current.buttons.indices, id: \.self) { index in
                        let action = prefs.current.buttons[index].action
                        let spacing = CGFloat(prefs.current.buttons.count - 1) * 8
                        zone(.button(index), enabled: prefs.current.top && action.name != "Off") {
                            VStack(spacing: 6) {
                                Image(systemName: symbol(action.name)).font(.system(size: 19, weight: .semibold))
                                Text(action.label).font(.system(size: 13,weight: .medium))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }.padding(.horizontal,4)
                        }.frame(width: (width-spacing) * prefs.current.fractions[index])
                        .accessibilityLabel("Edit button \(index+1), \(action.label)")
                    }
                }.frame(height: height * 0.17)
                HStack(spacing: 8) {
                    side(.left, prefs.current.left).frame(width: rail)
                    VStack(spacing: 8) {
                        zone(.center, enabled: prefs.current.draw) {
                            ZStack {
                                Canvas { context, size in
                                    for x in stride(from: CGFloat(10), to: size.width, by: 17) {
                                        for y in stride(from: CGFloat(10), to: size.height, by: 17) {
                                            context.fill(Path(ellipseIn: CGRect(x:x,y:y,width:1.6,height:1.6)),with:.color(.white.opacity(0.085)))
                                        }
                                    }
                                }
                                VStack(spacing: 10) {
                                    Image(systemName: "scribble.variable").font(.system(size: 39)).foregroundStyle(.cyan)
                                    Text("Drawings").font(.headline)
                                    let count = prefs.current.drawings.count
                                    Text(!prefs.current.draw ? "Off" : count == 0 ? "Click to teach a gesture" : "\(count) saved · Click to edit")
                                        .font(.callout).foregroundStyle(.white.opacity(0.7))
                                }
                            }
                        }.accessibilityLabel("Edit center drawings")
                        let bottom = prefs.current.bottom.mode
                        zone(.bottom, enabled: bottom != "Off") {
                            Label(bottom == "Off" ? "Add bottom slider" : bottom,
                                  systemImage: bottom == "Off" ? "plus" : "arrow.left.and.right")
                                .font(.callout.weight(.medium))
                        }.frame(height: bottom == "Off" ? 36 : height * 0.15)
                    }
                    side(.right, prefs.current.right).frame(width:rail)
                }
            }
            .frame(width:width,height:height)
            .padding(14)
            .background(LinearGradient(colors:[Color(white:0.19),Color(white:0.085)],startPoint:.top,endPoint:.bottom),
                        in:RoundedRectangle(cornerRadius:36))
            .overlay(RoundedRectangle(cornerRadius:36).stroke(.white.opacity(0.33),lineWidth:1))
            .shadow(color:.black.opacity(0.24),radius:8,y:5)
        }
    }

    private func zone<Content: View>(_ region: Region, enabled: Bool, @ViewBuilder content: () -> Content) -> some View {
        let highlighted = hover == region
        let shape = RoundedRectangle(cornerRadius: 15)
        return Button { selection = region } label: {
            content()
                .foregroundStyle(.white.opacity(enabled || highlighted ? 1 : 0.55))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(highlighted ? Color.blue.opacity(0.32) : Color.white.opacity(region == .center ? 0.035 : 0.095),in:shape)
                .overlay(shape.strokeBorder(highlighted ? Color.cyan : .white.opacity(0.12),
                                            style:StrokeStyle(lineWidth:highlighted ? 1.5 : 1,dash:enabled ? [] : [5,4])))
                .clipShape(shape).contentShape(shape)
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside { hover = region } else if hover == region { hover = nil }
            }
    }

    private func side(_ region: Region, _ strip: Strip) -> some View {
        zone(region, enabled:strip.mode != "Off") {
            VStack(spacing:12) {
                Image(systemName:symbol(strip.mode)).font(.system(size:20))
                GeometryReader { box in
                    let fraction = region == .left ? 0.42 : 0.63
                    ZStack(alignment:.bottom) {
                        Capsule().fill(.white.opacity(0.14))
                        Capsule().fill(region == .left ? Color.orange : Color.blue)
                            .frame(height:box.size.height * fraction)
                        Circle().fill(.white).frame(width:14,height:14)
                            .offset(y:7 - box.size.height * fraction)
                    }.frame(width:14).frame(maxWidth:.infinity)
                }.opacity(strip.mode == "Off" ? 0.2 : 1)
                Text(strip.mode).font(.caption.weight(.medium)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.75)
            }.padding(.vertical,18).padding(.horizontal,4)
        }.accessibilityLabel("Edit \(region == .left ? "left" : "right") slider, \(strip.mode)")
    }

    private func symbol(_ name: String) -> String {
        switch name {
        case "Previous": "backward.fill"
        case "Play / pause": "playpause.fill"
        case "Next": "forward.fill"
        case "Volume": "speaker.wave.2.fill"
        case "Brightness": "sun.max.fill"
        case "Scroll": "arrow.up.and.down"
        case "Zoom": "magnifyingglass"
        case "Copy": "doc.on.doc"
        case "Paste": "doc.on.clipboard"
        case "Undo": "arrow.uturn.backward"
        case "Back": "chevron.left"
        case "Forward": "chevron.right"
        case "Off": "plus"
        default: "command"
        }
    }

    private func editor(_ region: Region) -> some View {
        let title: String = switch region {
        case .button(let index): "Top button \(index+1)"
        case .left: "Left slider"
        case .right: "Right slider"
        case .bottom: "Bottom slider"
        case .center: "Center drawings"
        case .options: "Activation & feedback"
        }
        return VStack(spacing:0) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                Button("Done") { selection = nil }.keyboardShortcut(.defaultAction)
            }.padding(18)
            Form {
                switch region {
                case .left, .right, .bottom:
                    StripEditor(label:"Action",strip:region == .left ? $prefs.current.left : region == .right ? $prefs.current.right : $prefs.current.bottom)
                    Picker("Change per full swipe · All sliders",selection:$gain) {
                        ForEach(0..<4,id: \.self) { Text("\(($0+1)*25) points") }
                    }.onChange(of:gain) { _, value in gainChanged(value) }
                case .button(let index):
                    if prefs.current.buttons.indices.contains(index) {
                        Toggle("Enable top row",isOn:$prefs.current.top)
                        HStack {
                            Text("Action")
                            Spacer()
                            CommandEditor(command:$prefs.current.buttons[index].action)
                        }
                        if prefs.current.buttons.count <= 3 {
                            Stepper("Width ×\(prefs.current.buttons[index].width)",value:$prefs.current.buttons[index].width,in:1...5)
                        }
                        HStack {
                            Button("Add button") {
                                prefs.current.buttons.append(PadButton(action:Command("Copy")))
                                selection = .button(prefs.current.buttons.count-1)
                            }.disabled(prefs.current.buttons.count >= 8)
                            Spacer()
                            Button("Remove button",role:.destructive) {
                                selection = nil
                                prefs.current.buttons.remove(at:index)
                            }.disabled(prefs.current.buttons.count == 1)
                        }
                    }
                case .center:
                    Toggle("Center drawings",isOn:$prefs.current.draw)
                    Text("Choose Train, hold your activation keys and draw the same shape three times. Lift your finger after each stroke.")
                    ForEach(prefs.current.drawings.indices,id: \.self) { index in
                        HStack {
                            TextField("Name",text:$prefs.current.drawings[index].name).frame(width:100)
                            CommandEditor(command:$prefs.current.drawings[index].action)
                            Text("\(prefs.current.drawings[index].samples.count)/3")
                            Button(prefs.learning == index ? "Stop" : "Train") {
                                if prefs.learning == index { prefs.learning = nil }
                                else {
                                    prefs.current.drawings[index].samples = []
                                    prefs.current.draw = true
                                    prefs.learning = index
                                    selection = nil
                                }
                            }
                            Button("Delete",systemImage:"trash") {
                                prefs.learning = nil
                                prefs.current.drawings.remove(at:index)
                            }.labelStyle(.iconOnly)
                        }
                    }
                    Button("Add drawing") { prefs.current.drawings.append(Drawing()) }
                case .options:
                    Section("Hold all selected keys") {
                        LazyVGrid(columns:Array(repeating: GridItem(.flexible()), count:3),alignment:.leading) {
                            ForEach(Preferences.modifiers,id: \.1) { label, mask in
                                Toggle(label,isOn:Binding(get:{ prefs.trigger & mask != 0 },set:{ on in
                                    if on { prefs.trigger |= mask }
                                    else if prefs.trigger != mask { prefs.trigger &= ~mask }
                                })).toggleStyle(.checkbox)
                            }
                        }
                    }
                    Picker("Overlay",selection:$prefs.feedback) {
                        ForEach(["Compact","Full pad","Hidden"],id: \.self) { Text($0) }
                    }
                    Toggle("Show near pointer",isOn:$prefs.nearPointer)
                    Toggle("Haptic feedback on slider steps",isOn:$prefs.haptics)
                }
            }.formStyle(.grouped)
        }.frame(width:region == .center ? 710 : 590, height:region == .center || region == .options ? 400 : 310)
    }
}
