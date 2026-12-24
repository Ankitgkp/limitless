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
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "trackpad").font(.title)
                Text(prefs.status).lineLimit(2)
                Spacer()
                Button("Disable", action: disable)
                Button("Enable", action: enable).buttonStyle(.borderedProminent)
            }.padding(.horizontal,20).padding(.top,16)
            HStack {
                Picker("Layout",selection: $prefs.selected) {
                    ForEach(prefs.layouts.keys.sorted(),id: \.self) { Text($0) }
                }
                Button("Add app…") { prefs.addApp() }
                Menu("Preset") {
                    ForEach(Layout.presets,id: \.self) { name in
                        Button(name) { prefs.learning = nil; prefs.current = Layout.preset(name) }
                    }
                }.fixedSize()
                Menu("Layout options") {
                    Button("Import JSON…") { prefs.transfer(importing: true) }
                    Button("Export JSON…") { prefs.transfer(importing: false) }
                    if prefs.selected != "Default" {
                        Button("Remove override") {
                            let id = prefs.selected
                            prefs.selected = "Default"
                            prefs.layouts.removeValue(forKey: id)
                        }
                    }
                }.fixedSize()
            }.padding(.horizontal,20)
            Picker("Settings",selection: $tab) {
                Text("Controls").tag(0)
                Text("Buttons").tag(1)
                Text("Drawings").tag(2)
                Text("Activation & feedback").tag(3)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal,20)
            Form {
                switch tab {
                case 0:
                    Section("Edge actions") {
                        StripEditor(label:"Left",strip:$prefs.current.left)
                        StripEditor(label:"Right",strip:$prefs.current.right)
                        StripEditor(label:"Bottom",strip:$prefs.current.bottom)
                    }
                    Picker("Change per full-height swipe",selection:$gain) {
                        ForEach(0..<4,id: \.self) { Text("\(($0+1)*25) points") }
                    }.onChange(of: gain) { _, value in gainChanged(value) }
                case 1:
                    Toggle("Top buttons",isOn:$prefs.current.top)
                    ForEach(prefs.current.buttons.indices,id: \.self) { index in
                        HStack {
                            Text("\(index+1)")
                            CommandEditor(command:$prefs.current.buttons[index].action)
                            if prefs.current.buttons.count <= 3 {
                                Stepper("Width ×\(prefs.current.buttons[index].width)",value:$prefs.current.buttons[index].width,in:1...5)
                            }
                            Button("Remove",systemImage:"minus.circle") {
                                prefs.current.buttons.remove(at:index)
                            }.labelStyle(.iconOnly).disabled(prefs.current.buttons.count == 1)
                        }
                    }
                    Button("Add button") { prefs.current.buttons.append(PadButton(action:Command("Copy"))) }
                        .disabled(prefs.current.buttons.count >= 8)
                case 2:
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
                                }
                            }
                            Button("Delete",systemImage:"trash") {
                                prefs.learning = nil
                                prefs.current.drawings.remove(at:index)
                            }.labelStyle(.iconOnly)
                        }
                    }
                    Button("Add drawing") { prefs.current.drawings.append(Drawing()) }
                default:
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
            }.formStyle(.grouped).id(prefs.selected)
            if !prefs.message.isEmpty { Text(prefs.message).padding(.bottom,10) }
        }.frame(minWidth:740,minHeight:530)
    }
}
