// InputSwitch: a software KVM switch for your monitor.
//
// One monitor, two devices (your Mac and a console, a work laptop, a PC...). Press ⌥Q and the
// monitor switches its input to the other device; press it again to come back. It talks to the
// monitor over DDC/CI (the same wire as the video signal) using m1ddc, so no extra hardware.
//
// Optional: while the monitor shows the other device, macOS treats it as switched off, so your
// windows move to the laptop's own screen instead of staying stuck on a monitor you can't see.
//
// Also a CLI, for Raycast, Alfred, Shortcuts or a Stream Deck:
//   InputSwitch.app/Contents/MacOS/InputSwitch toggle | mac | other | status
import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Settings

enum Settings {
    static let d = UserDefaults.standard
    static var macInput: Int? {
        get { d.object(forKey: "macInput") as? Int }
        set { d.set(newValue, forKey: "macInput") }
    }
    static var otherInput: Int? {
        get { d.object(forKey: "otherInput") as? Int }
        set { d.set(newValue, forKey: "otherInput") }
    }
    static var otherName: String {
        get { d.string(forKey: "otherName") ?? "Other device" }
        set { d.set(newValue, forKey: "otherName") }
    }
    static var moveWindows: Bool {
        get { d.object(forKey: "moveWindows") as? Bool ?? true }
        set { d.set(newValue, forKey: "moveWindows") }
    }
    static var hotkeyOn: Bool {
        get { d.object(forKey: "hotkeyOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "hotkeyOn") }
    }
    static var hiddenDisplay: CGDirectDisplayID? {
        get { (d.object(forKey: "hiddenDisplay") as? Int).map { CGDirectDisplayID($0) } }
        set { d.set(newValue.map { Int($0) }, forKey: "hiddenDisplay") }
    }
}

/// Standard DDC input codes (VCP 0x60). Most monitors use these; some use their own numbers,
/// which is why "Use the input it's showing now" reads the real value from your monitor.
let presets: [(name: String, code: Int)] = [
    ("DisplayPort 1", 15), ("DisplayPort 2", 16), ("HDMI 1", 17), ("HDMI 2", 18),
    ("USB-C", 27), ("Thunderbolt / USB-C (Dell)", 25), ("DVI 1", 3), ("VGA", 1),
]

func inputName(_ code: Int?) -> String {
    guard let code else { return "not set" }
    return presets.first { $0.code == code }.map { "\($0.name) (\(code))" } ?? "input \(code)"
}

// MARK: - DDC (m1ddc)

let m1ddc = ["/opt/homebrew/bin/m1ddc", "/usr/local/bin/m1ddc"].first { FileManager.default.isExecutableFile(atPath: $0) }

@discardableResult
func run(_ path: String, _ args: [String]) -> (ok: Bool, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (false, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return (p.terminationStatus == 0 && !out.localizedCaseInsensitiveContains("could not"), out)
}

func ddcGet(_ what: String) -> Int? {
    guard let m1ddc else { return nil }
    let r = run(m1ddc, ["get", what])
    return r.ok ? Int(r.out) : nil
}

func ddcSet(_ what: String, _ value: Int) -> Bool {
    guard let m1ddc else { return false }
    for attempt in 1...5 {
        if run(m1ddc, ["set", what, "\(value)"]).ok { return true }
        if attempt < 5 { Thread.sleep(forTimeInterval: 0.6) }
    }
    return false
}

/// The input the monitor is showing right now (low byte: some monitors put flags in the high one).
func currentInput() -> Int? { ddcGet("input").map { $0 & 0xFF } }

// MARK: - Hiding the monitor from macOS while it shows the other device

typealias ConfigureDisplayEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

func configureDisplayEnabled() -> ConfigureDisplayEnabled? {
    guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
          let symbol = dlsym(handle, "CGSConfigureDisplayEnabled") else { return nil }
    return unsafeBitCast(symbol, to: ConfigureDisplayEnabled.self)
}

func onlineDisplays() -> [CGDirectDisplayID] {
    var count: UInt32 = 0
    CGGetOnlineDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetOnlineDisplayList(count, &ids, &count)
    return Array(ids.prefix(Int(count)))
}

func externalDisplay() -> CGDirectDisplayID? { onlineDisplays().first { CGDisplayIsBuiltin($0) == 0 } }
func hasBuiltinScreen() -> Bool { onlineDisplays().contains { CGDisplayIsBuiltin($0) != 0 } }

/// Only lasts for this login session: logging out, restarting or replugging always brings it back.
func setEnabled(_ id: CGDirectDisplayID, _ enabled: Bool) -> Bool {
    guard let fn = configureDisplayEnabled() else { return false }
    var cfg: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
    guard fn(cfg, id, enabled) == .success else { CGCancelDisplayConfiguration(cfg); return false }
    return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
}

// MARK: - Switching

func notify(_ message: String) {
    let text = message.replacingOccurrences(of: "\"", with: "'")
    _ = run("/usr/bin/osascript", ["-e", "display notification \"\(text)\" with title \"InputSwitch\""])
}

struct SwitchError: Error { let message: String }

func checkReady() throws -> (mac: Int, other: Int) {
    guard m1ddc != nil else { throw SwitchError(message: "m1ddc isn't installed. Run: brew install m1ddc") }
    guard let mac = Settings.macInput, let other = Settings.otherInput else {
        throw SwitchError(message: "Pick your two inputs first, from the InputSwitch menu.")
    }
    return (mac, other)
}

func toOther() throws {
    let (_, other) = try checkReady()
    let display = externalDisplay()
    guard ddcSet("input", other) else { throw SwitchError(message: "The monitor didn't accept the switch. Is DDC/CI turned on in its menu?") }
    if Settings.moveWindows, hasBuiltinScreen(), let display {
        Settings.hiddenDisplay = display
        Thread.sleep(forTimeInterval: 1.0)
        _ = setEnabled(display, false)
    }
}

func toMac() throws {
    let (mac, _) = try checkReady()
    if externalDisplay() == nil, let id = Settings.hiddenDisplay {
        _ = setEnabled(id, true)
        var waited = 0.0
        while externalDisplay() == nil && waited < 8 { Thread.sleep(forTimeInterval: 0.2); waited += 0.2 }
        Thread.sleep(forTimeInterval: 1.0)
    }
    Settings.hiddenDisplay = nil
    guard ddcSet("input", mac) else { throw SwitchError(message: "Couldn't switch the monitor back. Use its input button.") }
}

/// On the other device (or hidden from macOS) -> back to the Mac. Otherwise -> the other device.
func isOnOther() -> Bool {
    if externalDisplay() == nil && Settings.hiddenDisplay != nil { return true }
    guard let other = Settings.otherInput else { return false }
    return currentInput() == other
}

func toggle() throws { if isOnOther() { try toMac() } else { try toOther() } }

// MARK: - Command line

let args = Array(CommandLine.arguments.dropFirst())
if let cmd = args.first, !cmd.hasPrefix("-") {
    do {
        switch cmd {
        case "toggle": try toggle()
        case "mac": try toMac()
        case "other": try toOther()
        case "status": print(isOnOther() ? "Showing \(Settings.otherName)" : "Showing this Mac")
        default: print("Usage: InputSwitch [toggle|mac|other|status]"); exit(2)
        }
        exit(0)
    } catch let e as SwitchError {
        print(e.message); notify(e.message); exit(1)
    } catch { exit(1) }
}

// MARK: - Menu bar app

var switching = false

func switchInBackground(_ work: @escaping () throws -> Void) {
    guard !switching else { return }
    switching = true
    DispatchQueue.global().async {
        do { try work() } catch let e as SwitchError { notify(e.message) } catch {}
        DispatchQueue.main.async { switching = false }
    }
}

/// The key that types "q" on the current keyboard layout (falls back to the US Q key).
func keyCodeForQ() -> UInt32 {
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
          let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return UInt32(kVK_ANSI_Q) }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    return data.withUnsafeBytes { buf -> UInt32 in
        guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return UInt32(kVK_ANSI_Q) }
        for code in 0..<128 {
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var len = 0
            let st = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            if st == noErr, len == 1, chars[0] == UniChar(("q" as Unicode.Scalar).value) { return UInt32(code) }
        }
        return UInt32(kVK_ANSI_Q)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let brightnessLabel = NSTextField(labelWithString: "Brightness")
    let slider = NSSlider(value: 50, minValue: 0, maxValue: 100, target: nil, action: nil)
    let ddcQueue = DispatchQueue(label: "ddc")
    var pending: Int?
    var sending = false
    var hotKeyRef: EventHotKeyRef?

    func applicationDidFinishLaunching(_ note: Notification) {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.2.swap", accessibilityDescription: "InputSwitch")
            image?.isTemplate = true
            button.image = image
        }
        menu.delegate = self
        statusItem.menu = menu
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in switchInBackground(toggle); return noErr }, 1, &eventType, nil, nil)
        updateHotkey()
        if Settings.macInput == nil || Settings.otherInput == nil { DispatchQueue.main.async { self.statusItem.button?.performClick(nil) } }
    }

    func updateHotkey() {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        guard Settings.hotkeyOn else { return }
        let id = EventHotKeyID(signature: OSType(0x494E5357), id: 1) // 'INSW'
        if RegisterEventHotKey(keyCodeForQ(), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef) != noErr {
            notify("⌥Q is already used by another app.")
        }
    }

    func item(_ title: String, _ sel: Selector?, tag: Int = 0, on: Bool = false, enabled: Bool = true) -> NSMenuItem {
        let m = NSMenuItem(title: title, action: enabled ? sel : nil, keyEquivalent: "")
        m.target = self
        m.tag = tag
        m.state = on ? .on : .off
        return m
    }

    func inputMenu(selected: Int?, pick: Selector, useCurrent: Selector) -> NSMenu {
        let sub = NSMenu()
        sub.addItem(item("Use the input it's showing now", useCurrent))
        sub.addItem(.separator())
        for p in presets { sub.addItem(item("\(p.name) (\(p.code))", pick, tag: p.code, on: selected == p.code)) }
        sub.addItem(.separator())
        sub.addItem(item("Other number…", pick, tag: -1))
        return sub
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard m1ddc != nil else {
            menu.addItem(item("m1ddc isn't installed", nil, enabled: false))
            menu.addItem(item("Copy the install command (brew install m1ddc)", #selector(copyInstall)))
            menu.addItem(.separator())
            menu.addItem(item("Quit InputSwitch", #selector(quit)))
            return
        }
        let ready = Settings.macInput != nil && Settings.otherInput != nil
        let onOther = ready && isOnOther()
        menu.addItem(item(onOther ? "Switch back to this Mac" : "Switch to \(Settings.otherName)", #selector(doToggle), enabled: ready))
        if Settings.hotkeyOn { menu.items.last?.title += "   ⌥Q" }
        if !ready { menu.addItem(item("Pick both inputs below first", nil, enabled: false)) }
        menu.addItem(.separator())

        let macRow = item("This Mac: \(inputName(Settings.macInput))", nil)
        macRow.submenu = inputMenu(selected: Settings.macInput, pick: #selector(pickMac(_:)), useCurrent: #selector(useCurrentForMac))
        menu.addItem(macRow)
        let otherRow = item("\(Settings.otherName): \(inputName(Settings.otherInput))", nil)
        let otherMenu = inputMenu(selected: Settings.otherInput, pick: #selector(pickOther(_:)), useCurrent: #selector(useCurrentForOther))
        otherMenu.addItem(.separator())
        otherMenu.addItem(item("Rename \"\(Settings.otherName)\"…", #selector(renameOther)))
        otherRow.submenu = otherMenu
        menu.addItem(otherRow)
        menu.addItem(.separator())

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 56))
        brightnessLabel.frame = NSRect(x: 18, y: 32, width: 220, height: 18)
        brightnessLabel.font = .menuFont(ofSize: 13)
        brightnessLabel.stringValue = "Brightness: reading…"
        slider.frame = NSRect(x: 18, y: 6, width: 214, height: 22)
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        view.addSubview(brightnessLabel)
        view.addSubview(slider)
        let sliderItem = NSMenuItem()
        sliderItem.view = view
        menu.addItem(sliderItem)
        ddcQueue.async {
            let v = ddcGet("luminance")
            DispatchQueue.main.async {
                self.slider.isEnabled = v != nil
                if let v { self.slider.integerValue = v }
                self.brightnessLabel.stringValue = v.map { "Brightness: \($0)%" } ?? "Monitor not reachable right now"
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("Shortcut ⌥Q", #selector(toggleHotkey), on: Settings.hotkeyOn))
        menu.addItem(item("Move windows to the laptop screen while away", #selector(toggleMoveWindows), on: Settings.moveWindows))
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(item("Quit InputSwitch", #selector(quit)))
    }

    @objc func doToggle() { switchInBackground(toggle) }

    func askNumber(_ title: String) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "The DDC input code your monitor uses (VCP 0x60). Tip: switch the monitor to that input with its own buttons, then use \"Use the input it's showing now\" instead."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return Int(field.stringValue.trimmingCharacters(in: .whitespaces))
    }

    @objc func pickMac(_ sender: NSMenuItem) {
        Settings.macInput = sender.tag >= 0 ? sender.tag : askNumber("This Mac's input") ?? Settings.macInput
    }

    @objc func pickOther(_ sender: NSMenuItem) {
        Settings.otherInput = sender.tag >= 0 ? sender.tag : askNumber("\(Settings.otherName)'s input") ?? Settings.otherInput
    }

    @objc func useCurrentForMac() { readCurrent { Settings.macInput = $0 } }
    @objc func useCurrentForOther() { readCurrent { Settings.otherInput = $0 } }

    func readCurrent(_ save: @escaping (Int) -> Void) {
        ddcQueue.async {
            let v = currentInput()
            DispatchQueue.main.async {
                if let v { save(v); notify("Saved: \(inputName(v))") } else { notify("Couldn't read the monitor's input. Is DDC/CI on in its menu?") }
            }
        }
    }

    @objc func renameOther() {
        let alert = NSAlert()
        alert.messageText = "What's on the other input?"
        alert.informativeText = "For example PS5, Work laptop or Gaming PC."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = Settings.otherName
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { Settings.otherName = name }
    }

    @objc func sliderMoved(_ sender: NSSlider) {
        brightnessLabel.stringValue = "Brightness: \(sender.integerValue)%"
        pending = sender.integerValue
        sendLatest()
    }

    /// Sends only the latest slider value, one DDC command at a time.
    func sendLatest() {
        guard !sending, let v = pending else { return }
        pending = nil
        sending = true
        ddcQueue.async {
            _ = ddcSet("luminance", v)
            DispatchQueue.main.async { self.sending = false; self.sendLatest() }
        }
    }

    @objc func toggleHotkey() { Settings.hotkeyOn.toggle(); updateHotkey() }
    @objc func toggleMoveWindows() { Settings.moveWindows.toggle() }
    @objc func copyInstall() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew install m1ddc", forType: .string)
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch { notify("Move InputSwitch into Applications and try again.") }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
