import AppKit
import CoreAudio
import AudioToolbox
import ServiceManagement
import UniformTypeIdentifiers

/// Chinese or English, following the system language (or the one set for MyBar in System Settings).
/// The en.lproj and zh-Hant.lproj folders in the app are what makes macOS offer the choice.
let usesChinese = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false
func L(_ chinese: String, _ english: String) -> String { usesChinese ? chinese : english }

// MARK: - System controls (none of these need the Accessibility permission)

enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var device: AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        let rc = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return rc == noErr && id != kAudioObjectUnknown ? id : nil
    }
    static func get() -> Float? {
        guard let device else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value : nil
    }
    @discardableResult static func set(_ newValue: Float) -> Bool {
        guard let device else { return false }
        var value = min(max(newValue, 0), 1)
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }
    static func unmute() {
        guard let device else { return }
        var off: UInt32 = 0
        var a = address(kAudioDevicePropertyMute)
        if AudioObjectHasProperty(device, &a) {
            AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off)
        }
    }
}

/// True while any app is sending sound to an output, even if the volume is muted.
func isSoundPlaying() -> Bool {
    func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    var listAddress = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size) == noErr else { return true }
    var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &size, &processes) == noErr else { return true }
    return processes.contains { process in
        var a = address(kAudioProcessPropertyIsRunningOutput), running: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &a, 0, nil, &size, &running) == noErr && running != 0
    }
}

enum Brightness {
    private typealias Getter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Setter = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getter = dlsym(lib, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Getter.self) }
    private static let setter = dlsym(lib, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Setter.self) }

    private static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    static func get() -> Float? {
        guard let id = builtIn, let getter else { return nil }
        var value: Float = 0
        return getter(id, &value) == 0 ? value : nil
    }
    @discardableResult static func set(_ value: Float) -> Bool {
        guard let id = builtIn, let setter else { return false }
        return setter(id, min(max(value, 0), 1)) == 0
    }
}

func run(_ path: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { NSSound.beep() }
}

/// The system-wide "Now Playing" session: whatever plays, be it a web page, Spotify or Music.
enum Media {
    enum Command: Int32 { case toggle = 2, next = 4, previous = 5 }
    private typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool
    private static let lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private static let sender = dlsym(lib, "MRMediaRemoteSendCommand").map { unsafeBitCast($0, to: Send.self) }
    /// Tests set this to collect commands instead of disturbing the music.
    static var recorded: [Command]?
    @discardableResult static func send(_ command: Command) -> Bool {
        if recorded != nil { recorded!.append(command); return true }
        return sender?(command.rawValue, nil) ?? false
    }

    private static let script = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    const R = $.NSClassFromString('MRNowPlayingRequest');
    let title = '', artist = '', app = '', playing = false;
    try {
      playing = !!R.localIsPlaying;
      const info = R.localNowPlayingItem.nowPlayingInfo;
      const get = k => ObjC.unwrap(info.valueForKey('kMRMediaRemoteNowPlayingInfo' + k)) || '';
      title = get('Title'); artist = get('Artist');
      const client = R.localNowPlayingPlayerPath.client; // for web pages the parent is the browser
      app = ObjC.unwrap(client.parentApplicationBundleIdentifier) || ObjC.unwrap(client.bundleIdentifier) || '';
    } catch (e) {}
    JSON.stringify({ playing: playing, title: String(title), artist: String(artist), app: String(app) });
    """
    /// macOS only lets its own tools read the title, so ask osascript. Replies on the main queue; empty when nothing plays.
    static func readTrack(_ reply: @escaping (_ text: String, _ title: String, _ app: String) -> Void) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", script]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        DispatchQueue.global(qos: .utility).async {
            var text = "", title = "", app = ""
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], d["playing"] as? Bool == true {
                    text = [d["title"], d["artist"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " – ")
                    title = d["title"] as? String ?? ""
                    app = d["app"] as? String ?? ""
                }
            }
            DispatchQueue.main.async { reply(text, title, app) }
        }
    }

    enum Destination: Equatable { case app(String), safariTab, none }
    /// Where the song is playing. A browser other than Safari cannot be sent to the right tab, so it gets no action.
    static func destination(for app: String) -> Destination {
        if app.isEmpty { return .none }
        if app == "com.apple.Safari" { return .safariTab }
        let browsers = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        return browsers.contains { Bundle(url: $0)?.bundleIdentifier == app } ? .none : .app(app)
    }

    /// The tab named after the song, preferring music sites; else the only YouTube Music tab; else null.
    static let pickTab = """
    function pick(tabs, title) {
      const music = t => /^https:\\/\\/(music\\.youtube|www\\.youtube|open\\.spotify)\\.com\\//.test(t.url);
      const named = title ? tabs.filter(t => t.name.includes(title)) : [];
      if (named.length) return named.find(music) || named[0];
      const ytm = tabs.filter(t => t.url.startsWith('https://music.youtube.com/'));
      return ytm.length === 1 ? ytm[0] : null;
    }
    """
    private static let showTab = pickTab + """

    function run(argv) {
      const safari = Application('Safari'), tabs = [];
      safari.windows().forEach(w => {
        try { w.tabs().forEach(t => tabs.push({ w: w, t: t, name: t.name() || '', url: t.url() || '' })); } catch (e) {}
      });
      const hit = pick(tabs, argv[0]);
      if (!hit) return;
      hit.w.currentTab = hit.t;
      if (hit.w.miniaturized()) hit.w.miniaturized = false;
      hit.w.index = 1;
      safari.activate();
    }
    """
    /// macOS asks once whether MyBar may control Safari. Without that permission, or without a match, nothing happens.
    static func showSafariTab(_ title: String) { run("/usr/bin/osascript", ["-l", "JavaScript", "-e", showTab, title]) }
}

// MARK: - App

/// Thin line with a round knob, matching the line icons. Display only: the gesture lives on the view around it.
final class SliderView: NSView {
    var value: CGFloat = 0 { didSet { needsDisplay = true } }
    var icon: NSImage? { didSet { needsDisplay = true } }
    private let left: CGFloat = 38, right: CGFloat = 12
    var trackLength: CGFloat { max(bounds.width - left - right, 1) }

    override func draw(_: NSRect) {
        let y = bounds.midY, x = left + trackLength * value, color = NSColor.white
        func line(from a: CGFloat, to b: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: a, y: y - 1.5, width: max(b - a, 0), height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        }
        line(from: left, to: left + trackLength, NSColor(white: 0.3, alpha: 1))
        line(from: left, to: x, color)
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 8, y: y - 8, width: 16, height: 16)).fill()
        if let icon {
            icon.draw(in: NSRect(x: 17 - icon.size.width / 2, y: y - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
        }
    }
}

/// 25 minutes of focus, then 5 of rest that starts by itself; the next round waits for a long press. Four rounds make a set.
final class Pomodoro {
    enum Phase { case focus, rest }
    enum State { case idle, running, paused }
    enum Event { case focusEnded, restEnded, missed }
    static let rounds = 4
    var now: () -> Date = { Date() }
    private(set) var phase = Phase.focus
    private(set) var state = State.idle
    /// Focus rounds finished in this set.
    private(set) var done = 0
    /// Full sets of four finished since the last reset.
    private(set) var sets = 0
    private var left: TimeInterval = 25 * 60
    private var end = Date.distantPast
    /// When the latest focus round began. The count belongs to that day.
    private var began = Date.distantPast

    var length: TimeInterval { phase == .focus ? 25 * 60 : 5 * 60 }
    var remaining: TimeInterval { state == .running ? max(end.timeIntervalSince(now()), 0) : left }
    /// The small allowance keeps a timer that fires slightly late from skipping a second.
    var text: String {
        let s = Int(max(ceil(remaining - 0.1), 0))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    /// Rounds from an earlier day no longer count. A round under way at midnight is left to finish, with its break.
    @discardableResult func startNewDay() -> Bool {
        guard phase == .focus, state == .idle, done + sets > 0, !Calendar.current.isDate(began, inSameDayAs: now()) else { return false }
        done = 0
        sets = 0
        return true
    }
    func toggle() {
        startNewDay()
        if state == .idle && phase == .focus { began = now() }
        if state == .running { left = remaining; state = .paused } else { end = now().addingTimeInterval(left); state = .running }
    }
    /// Picks up where things stood before the app was restarted. A date in the past means nothing was running.
    func resume(until date: Date, resting: Bool, finished: Int) {
        phase = resting ? .rest : .focus
        sets = max(finished - (resting ? 1 : 0), 0) / Self.rounds
        done = finished - sets * Self.rounds
        left = length
        began = now()
        if date > now() { end = date; state = .running }
    }
    /// Ends the session: back to a fresh first round.
    func reset() {
        done = 0
        sets = 0
        begin(.focus)
    }
    private func begin(_ next: Phase) {
        if next == .focus && done >= Self.rounds { done = 0; sets += 1 }
        phase = next
        state = .idle
        left = length
    }
    func tick() -> Event? {
        guard state == .running, remaining <= 0 else { return nil }
        let late = now().timeIntervalSince(end) > 60 // the Mac was asleep when time ran out
        let ended = phase
        if ended == .focus { done += 1 }
        begin(ended == .focus && !late ? .rest : .focus)
        if phase == .rest { toggle() }
        return late ? .missed : ended == .focus ? .focusEnded : .restEnded
    }
}

final class PomodoroView: NSView {
    enum Style: String, CaseIterable {
        case ring, line, dots
        var name: String {
            switch self {
            case .ring: return L("進度環", "Ring")
            case .line: return L("底線", "Line")
            case .dots: return L("輪數圓點", "Round Dots")
            }
        }
    }
    static func color(_ phase: Pomodoro.Phase) -> NSColor {
        phase == .focus ? NSColor(srgbRed: 1, green: 0.62, blue: 0.47, alpha: 1) : NSColor(srgbRed: 0.40, green: 0.87, blue: 0.70, alpha: 1)
    }
    let timer: Pomodoro
    var style = Style.ring { didSet { needsDisplay = true } }
    /// Time just ran out: the whole view breathes for a moment.
    var flashing = false
    /// The round under way, in a layer of its own so that the system can fade it smoothly without redrawing.
    let current = CAShapeLayer()
    /// The time of day such as "3:07 pm". The line style leaves out the am or pm, and the dots leave out the time.
    var clockText = "" { didSet { if clockText != oldValue { needsDisplay = true } } }
    private var clockString: NSAttributedString {
        let result = NSMutableAttributedString(string: clockText, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .regular), .foregroundColor: NSColor.white])
        if let space = clockText.firstIndex(of: " ") {
            result.addAttribute(.font, value: NSFont.systemFont(ofSize: 10), range: NSRange(space..., in: clockText))
        }
        return result
    }
    private var shortClock: NSAttributedString {
        let all = clockString
        return all.attributedSubstring(from: NSRange(location: 0, length: clockText.prefix { $0 != " " }.utf16.count))
    }
    /// How far the line reaches: the word and the countdown.
    static let lineWidth: CGFloat = 81
    var widthNeeded: CGFloat {
        switch style {
        case .ring: return ceil(clockString.size().width) + 91
        case .line: return ceil(shortClock.size().width) + Self.lineWidth + 24
        case .dots: return 146
        }
    }

    init(_ timer: Pomodoro) { self.timer = timer
        super.init(frame: .zero)
        wantsLayer = true
        current.fillColor = nil
        current.lineWidth = 1.5
        current.contentsScale = 2
        current.isHidden = true
        layer?.addSublayer(current)
    }
    /// Fades out and back in, over and over, like a sleeping Mac's light. `period` is one whole breath.
    static func breathe(_ layer: CALayer?, _ on: Bool, period: Double) {
        guard on else { layer?.removeAnimation(forKey: "breath"); return }
        guard let layer, layer.animation(forKey: "breath") == nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.12
        fade.duration = period / 2
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "breath")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_: NSRect) {
        let color = Self.color(timer.phase), grey = NSColor(white: 0.36, alpha: 1), y = bounds.midY, right = bounds.maxX - 8
        Self.breathe(layer, flashing, period: 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        current.isHidden = style != .dots || timer.done >= Pomodoro.rounds
        Self.breathe(current, !current.isHidden && timer.state == .running && !flashing, period: 4)
        let paused = timer.state == .paused
        func text(_ string: String, _ size: CGFloat, _ color: NSColor) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: color])
        }
        let time = text(timer.text, 16, paused ? NSColor(white: 0.6, alpha: 1) : .white), size = time.size()
        let share = CGFloat(timer.remaining / timer.length), timeLeft = right - size.width
        let marks = right - text("00:00", 16, .white).size().width // stays put when the minutes drop to one digit
        let word = text(paused ? L("暫停", "Pause") : timer.phase == .focus ? L("專注", "Focus") : L("休息", "Break"), 12, color)
        func circle(_ x: CGFloat, _ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        switch style {
        case .ring:
            // The countdown keeps to the ring, and the time stays on the right, where the clock has it.
            let day = clockString, x: CGFloat = 14, track = circle(x, 8)
            time.draw(at: NSPoint(x: x + 15, y: y - size.height / 2))
            track.lineWidth = 2; grey.setStroke(); track.stroke()
            day.draw(at: NSPoint(x: right - day.size().width, y: y - size.height / 2))
            guard share > 0 else { break }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: x, y: y), radius: 8, startAngle: 90, endAngle: 90 - 360 * share, clockwise: true)
            arc.lineWidth = 2; arc.lineCapStyle = .round; color.setStroke(); arc.stroke()
        case .line:
            let width = Self.lineWidth, bottom = y - 11, day = shortClock, daySize = day.size()
            day.draw(at: NSPoint(x: min(10, right - width - 14 - daySize.width), y: y - daySize.height / 2))
            time.draw(at: NSPoint(x: timeLeft, y: y - size.height / 2 + 3))
            word.draw(at: NSPoint(x: right - width, y: y - 4.5))
            for (w, c) in [(width, grey), (width * share, color)] {
                c.setFill()
                NSBezierPath(roundedRect: NSRect(x: right - width, y: bottom, width: w, height: 2), xRadius: 1, yRadius: 1).fill()
            }
        case .dots:
            time.draw(at: NSPoint(x: timeLeft, y: y - size.height / 2))
            word.draw(at: NSPoint(x: min(10, marks - 59 - word.size().width), y: y - word.size().height / 2))
            for i in 0..<Pomodoro.rounds {
                let x = marks - 14 - CGFloat(Pomodoro.rounds - 1 - i) * 11
                if i < timer.sets { // one short line for every full set, four at most
                    color.setFill()
                    NSBezierPath(roundedRect: NSRect(x: x - 4, y: y - 10, width: 8, height: 2), xRadius: 1, yRadius: 1).fill()
                }
                if i < timer.done { color.setFill(); circle(x, 4).fill(); continue }
                if i == timer.done {
                    current.path = CGPath(ellipseIn: CGRect(x: x - 3.25, y: y - 3.25, width: 6.5, height: 6.5), transform: nil)
                    current.strokeColor = color.cgColor
                    continue
                }
                grey.setStroke()
                let ring = circle(x, 3.25); ring.lineWidth = 1.5; ring.stroke()
            }
        }
    }
}

/// Lets touches reach the button underneath.
final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class App: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate, NSGestureRecognizerDelegate {
    /// The brightness and volume buttons, with the slider that covers them during a swipe.
    static let controlsWidth: CGFloat = 160
    let controls = NSView()
    let controlRow = NSStackView()
    let slider = SliderView()
    lazy var controlsWide = controls.widthAnchor.constraint(equalToConstant: Self.controlsWidth)
    var slidesBrightness = true
    var slideValue: Float = 0
    var slideX: CGFloat = 0
    var sliding = false
    var sliderClose: DispatchWorkItem?

    static let tray = NSTouchBarItem.Identifier("local.mybar.tray")

    let bar = NSTouchBar()
    var trayItem: NSCustomTouchBarItem!
    var buttons: [String: NSButton] = [:]
    var status: NSStatusItem!
    var timer: Timer?
    var shown = false
    /// Set from the menu: keep the built-in Touch Bar in every app.
    var alwaysNative = false
    var trayButton: NSButton!
    var trayText = ""
    let trayLabel = PassthroughLabel(labelWithString: "")
    let trackLabel = PassthroughLabel(labelWithString: "")
    var setPresence: (@convention(c) (NSString, Bool) -> Void)?
    /// App icons in the middle of the bar. Edited from the menu, stored in UserDefaults.
    let appRow = NSStackView()
    var shortcuts: [String] {
        UserDefaults.standard.stringArray(forKey: "shortcuts") ?? ["com.anthropic.claudefordesktop", "notion.id", "com.apple.Safari", "jp.naver.line.mac", "com.microsoft.Word"]
    }
    /// More icons than this no longer fit between the song title and the brightness keys.
    static let maxShortcuts = 8
    var appPanel: NSOpenPanel?
    /// Apps that keep their own Touch Bar. Edited from the menu, stored in UserDefaults.
    var nativeApps: [String] {
        UserDefaults.standard.stringArray(forKey: "nativeApps") ?? ["com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint"]
    }
    var track = ""
    var trackTitle = ""
    var trackApp = ""
    var swipeStart: CGFloat = 0
    /// One swipe over the title changes one song, and must not also count as a tap.
    var swiped = false
    var readingTrack = false
    var lastRead = Date.distantPast
    var quickUntil = Date.distantPast
    var hintUntil = Date.distantPast
    /// A label rather than a button: borderless Touch Bar buttons draw their text grey.
    let clock: PassthroughLabel = {
        let label = PassthroughLabel(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 16, weight: .regular)
        label.textColor = .white
        return label
    }()
    /// Holds the clock and the pomodoro timer, one of which shows; the button underneath takes the taps.
    let clockBox = NSView()
    let pomodoro = Pomodoro()
    lazy var pomodoroView = PomodoroView(pomodoro)
    var pomodoroTimer: Timer?
    var pomodoroActivity: NSObjectProtocol?
    var flashUntil = Date.distantPast
    var clockHeld = false
    var clockTextWidth: CGFloat = 0
    lazy var clockLabelWidth = clock.widthAnchor.constraint(equalToConstant: 0)
    var showsPomodoro = false {
        didSet { clock.isHidden = showsPomodoro; pomodoroView.isHidden = !showsPomodoro; pomodoroView.needsDisplay = true; fitClock() }
    }
    lazy var clockWidth = clockBox.widthAnchor.constraint(equalToConstant: 0)
    static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f
    }
    let clockFormat = App.formatter("EEE d MMM, h:mm a")
    let slotFormat = App.formatter("h:mm a")

    func applicationDidFinishLaunching(_: Notification) {
        makeButton("collapse", symbol: "chevron.down", label: L("收回 MyBar", "Hide MyBar"), #selector(hide))
        makeButton("shot", symbol: "camera", label: L("截圖", "Screenshot"), #selector(screenshot))
        makeButton("track", title: "", #selector(openPlayer))
        makeButton("play", symbol: "playpause", label: L("播放或暫停", "Play or pause"), #selector(playPause))
        makeButton("dim", symbol: "sun.min", label: L("降低亮度", "Decrease brightness"), #selector(brightnessDown))
        makeButton("bright", symbol: "sun.max", label: L("提高亮度", "Increase brightness"), #selector(brightnessUp))
        makeButton("quiet", symbol: "speaker.wave.1", label: L("降低音量", "Decrease volume"), #selector(volumeDown))
        makeButton("loud", symbol: "speaker.wave.3", label: L("提高音量", "Increase volume"), #selector(volumeUp))
        onSwipe(buttons["track"]!, #selector(swipeTrack))
        setUpClock()
        buttons["track"]!.widthAnchor.constraint(lessThanOrEqualToConstant: 140).isActive = true
        buttons["track"]!.lineBreakMode = .byTruncatingTail
        trackLabel.font = buttons["track"]!.font
        trackLabel.textColor = NSColor(white: 0.92, alpha: 1)
        trackLabel.lineBreakMode = .byTruncatingTail
        trackLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        trackLabel.translatesAutoresizingMaskIntoConstraints = false
        buttons["track"]!.addSubview(trackLabel)
        NSLayoutConstraint.activate([
            trackLabel.leadingAnchor.constraint(equalTo: buttons["track"]!.leadingAnchor),
            trackLabel.trailingAnchor.constraint(equalTo: buttons["track"]!.trailingAnchor),
            trackLabel.centerYAnchor.constraint(equalTo: buttons["track"]!.centerYAnchor)])

        let order = ["collapse", "shot", "play", "track", "apps", NSTouchBarItem.Identifier.flexibleSpace.rawValue, "controls", "clock"]
        setUpControls()
        bar.delegate = self
        bar.defaultItemIdentifiers = order.map { NSTouchBarItem.Identifier($0) }
        bar.principalItemIdentifier = .init("apps") // centred on the Touch Bar
        appRow.spacing = 10
        rebuildShortcuts()

        trayItem = NSCustomTouchBarItem(identifier: Self.tray)
        trayButton = NSButton(title: "", target: self, action: #selector(show))
        // A label on top, because the button shrinks its own image and text to about 40 pt.
        trayLabel.translatesAutoresizingMaskIntoConstraints = false
        trayButton.addSubview(trayLabel)
        trayLabel.centerXAnchor.constraint(equalTo: trayButton.centerXAnchor).isActive = true
        trayLabel.centerYAnchor.constraint(equalTo: trayButton.centerYAnchor).isActive = true
        trayItem.view = trayButton
        NSTouchBarItem.addSystemTrayItem(trayItem)
        let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
        if let f = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
            unsafeBitCast(f, to: (@convention(c) (Bool) -> Void).self)(false)
        }
        if let f = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") {
            setPresence = unsafeBitCast(f, to: (@convention(c) (NSString, Bool) -> Void).self)
        }
        claimSlot()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "rectangle.grid.3x1", accessibilityDescription: "MyBar")
        status.menu = NSMenu()
        status.menu?.delegate = self

        // Music and Spotify announce track changes, which makes the title update at once; web players are polled.
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(playerChanged), name: .init("com.apple.Music.playerInfo"), object: nil)
        center.addObserver(self, selector: #selector(playerChanged), name: .init("com.spotify.client.PlaybackStateChanged"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appSwitched), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        for name in ["nowPlayingApplicationIsPlayingDidChange", "activePlayerPathDidChange"] {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
                DispatchQueue.main.async { delegate.playbackChanged() }
            }, "com.apple.MediaRemote.\(name)" as CFString, nil, .deliverImmediately)
        }

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.3
        follow(NSWorkspace.shared.frontmostApplication)
        if let i = CommandLine.arguments.firstIndex(of: "--menutest"), i + 1 < CommandLine.arguments.count {
            menuTest(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--slidetest"), i + 1 < CommandLine.arguments.count {
            slideTest(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--pomodorotest"), i + 1 < CommandLine.arguments.count {
            pomodoroTest(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--titletest"), i + 1 < CommandLine.arguments.count {
            titleTest(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--dimtest"), i + 1 < CommandLine.arguments.count {
            dimTest(CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--login-on"), i + 1 < CommandLine.arguments.count {
            if SMAppService.mainApp.status != .enabled { toggleLogin() }
            try? "login status \(SMAppService.mainApp.status.rawValue) (1 = enabled)\n".write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
            selfTest(CommandLine.arguments[i + 1])
        }
    }

    // MARK: Touch Bar

    func makeButton(_ id: String, symbol: String? = nil, title: String = "", label: String = "", _ action: Selector?) {
        let b: NSButton
        // Colouring the symbol itself matters: borderless Touch Bar buttons draw uncoloured ones about 30% darker.
        let style = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            .applying(.init(paletteColors: [NSColor.white]))
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(style) {
            b = NSButton(image: image, target: self, action: action)
            b.widthAnchor.constraint(equalToConstant: 34).isActive = true
        } else {
            b = NSButton(title: title, target: self, action: action)
            b.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        }
        b.isBordered = false
        b.contentTintColor = .white
        buttons[id] = b
    }

    func onLongPress(_ view: NSView, _ action: Selector) {
        let g = NSPressGestureRecognizer(target: self, action: action)
        g.allowedTouchTypes = .direct
        g.minimumPressDuration = 0.7
        g.delegate = self
        view.addGestureRecognizer(g)
    }

    func view(for id: String) -> NSView? {
        switch id {
        case "clock": return clockBox
        case "apps": return appRow
        case "controls": return controls
        default: return buttons[id]
        }
    }

    // MARK: Swipe slider

    func setUpControls() {
        controlRow.spacing = 8
        for id in ["dim", "bright", "quiet", "loud"] { controlRow.addArrangedSubview(buttons[id]!) }
        for view in [controlRow, slider] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            controls.addSubview(view)
            view.trailingAnchor.constraint(equalTo: controls.trailingAnchor).isActive = true
            view.centerYAnchor.constraint(equalTo: controls.centerYAnchor).isActive = true
        }
        slider.leadingAnchor.constraint(equalTo: controls.leadingAnchor).isActive = true
        slider.heightAnchor.constraint(equalToConstant: 30).isActive = true
        controls.heightAnchor.constraint(equalToConstant: 30).isActive = true
        controlsWide.isActive = true
        slider.isHidden = true
        onSwipe(controls, #selector(slide))
    }
    func onSwipe(_ view: NSView, _ action: Selector) {
        let pan = NSPanGestureRecognizer(target: self, action: action)
        pan.allowedTouchTypes = .direct
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }
    /// Without this the buttons' own touch handling could keep the swipe from starting.
    func gestureRecognizer(_: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith _: NSGestureRecognizer) -> Bool { true }

    @objc func slide(_ g: NSPanGestureRecognizer) {
        // Window coordinates: the controls themselves widen while the finger is down.
        let x = g.location(in: nil).x
        switch g.state {
        case .began:
            if slider.isHidden { // left pair is brightness, right pair is volume
                slidesBrightness = g.location(in: controls).x - g.translation(in: controls).x < controls.bounds.midX
            }
            beginSlide(at: x)
        case .changed: moveSlide(to: x)
        case .ended, .cancelled, .failed: endSlide()
        default: break
        }
    }
    func beginSlide(at x: CGFloat) {
        guard let now = slidesBrightness ? Brightness.get() : Volume.get() else {
            hint(cannotSet(slidesBrightness ? brightnessName : volumeName))
            return
        }
        sliderClose?.cancel()
        sliding = true
        slideValue = now
        slideX = x
        slider.value = CGFloat(now)
        slider.icon = buttons[slidesBrightness ? "bright" : "loud"]!.image
        // Widen towards the app icons, as far as they leave room (the Touch Bar is 1004 pt wide).
        let iconsEnd = 502 + appRow.fittingSize.width / 2
        controlsWide.constant = min(max(1004 - clockWidth.constant - 8 - iconsEnd - 16, Self.controlsWidth), 250)
        controlRow.alphaValue = 0
        slider.isHidden = false
    }
    func moveSlide(to x: CGFloat) {
        guard sliding else { return }
        // Step by step, so that turning back at either end responds at once.
        slideValue = min(max(slideValue + Float((x - slideX) / slider.trackLength), 0), 1)
        slideX = x
        slider.value = CGFloat(slideValue)
        if slidesBrightness {
            Brightness.set(slideValue)
            matchScreenBrightness()
        } else {
            if slideValue > 0 { Volume.unmute() }
            Volume.set(slideValue)
        }
    }
    /// Leaves the slider up briefly for another swipe. Lifting the finger must not also count as a tap.
    func endSlide() {
        guard sliding else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.sliding = false }
        let close = DispatchWorkItem { [weak self] in self?.closeSlider() }
        sliderClose = close
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: close)
    }
    func closeSlider() {
        sliderClose?.cancel()
        slider.isHidden = true
        controlRow.alphaValue = 1
        controlsWide.constant = Self.controlsWidth
    }

    func rebuildShortcuts() {
        appRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for id in shortcuts {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 24, height: 24)
            icon.accessibilityDescription = FileManager.default.displayName(atPath: url.path)
            let b = NSButton(image: icon, target: self, action: #selector(openShortcut))
            b.isBordered = false
            b.identifier = .init(id)
            b.widthAnchor.constraint(equalToConstant: 34).isActive = true
            appRow.addArrangedSubview(b)
        }
    }
    @objc func openShortcut(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { self.hint(L("無法開啟", "Can't open")) } }
        }
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard let b = view(for: id.rawValue) else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = b
        // When space runs out, drop the song title first.
        item.visibilityPriority = id.rawValue == "track" ? .low : .high
        return item
    }

    @objc func show() {
        NSTouchBar.presentSystemModalTouchBar(bar, placement: 1, systemTrayItemIdentifier: Self.tray)
        shown = true
    }
    @objc func hide() {
        NSTouchBar.minimizeSystemModalTouchBar(bar)
        shown = false
        claimSlot()
    }
    /// macOS gives third-party apps one shared 55 pt slot beside the brightness and volume keys.
    func claimSlot() { setPresence?(Self.tray.rawValue as NSString, true) }

    @objc func appSwitched(_ n: Notification) {
        follow(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
    func follow(_ front: NSRunningApplication?) {
        if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        let native = alwaysNative || front?.bundleIdentifier.map(nativeApps.contains) ?? false
        if native { hide() } else if !shown { show() }
    }
    @objc func woke() { if shown { show() } }

    func refresh() {
        let time = clockFormat.string(from: Date())
        if clock.stringValue != time {
            let text = NSMutableAttributedString(string: time, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .regular), .foregroundColor: NSColor.white])
            if let comma = time.firstIndex(of: ",") { // the date part is smaller than the time
                text.addAttributes([.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor(white: 0.92, alpha: 1)],
                                   range: NSRange(time.startIndex...comma, in: time))
            }
            clock.attributedStringValue = text
            clockTextWidth = ceil(text.size().width) + 8 // the label clips its last letter at its natural width
            pomodoroView.clockText = slotFormat.string(from: Date())
            fitClock()
        }
        matchScreenBrightness()
        if pomodoro.startNewDay() { pomodoroView.needsDisplay = true }
        updateSlot()
        if Date() >= hintUntil { setTitle("track", UserDefaults.standard.string(forKey: "testTrack") ?? track) }
        if shown { readTrackIfDue() }
    }
    func setTitle(_ id: String, _ text: String) {
        guard let b = buttons[id] else { return }
        if b.title != text {
            if id == "track" { // the button only sets the width and takes the taps; its own text would be drawn grey
                b.attributedTitle = NSAttributedString(string: text, attributes: [.font: b.font!, .foregroundColor: NSColor.clear])
                trackLabel.stringValue = text
            } else { b.title = text }
        }
        if id == "track" { b.isHidden = text.isEmpty }
    }
    /// A small "pm" leaves room for larger digits; "10:59 pm" must fit the fixed 55 pt slot.
    /// The small slot shows the time, or the countdown while a pomodoro is under way.
    func updateSlot() {
        if pomodoro.state == .idle {
            setTray(UserDefaults.standard.string(forKey: "testTime") ?? slotFormat.string(from: Date()))
        } else {
            setTray(pomodoro.text, PomodoroView.color(pomodoro.phase))
        }
    }
    static func slotText(_ text: String, _ color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium), .foregroundColor: color])
        if let space = text.firstIndex(of: " ") {
            result.addAttribute(.font, value: NSFont.systemFont(ofSize: 8.5, weight: .medium), range: NSRange(space..., in: text))
        }
        return result
    }
    func setTray(_ text: String, _ color: NSColor = .white) {
        guard trayText != text else { return }
        trayText = text
        trayLabel.attributedStringValue = Self.slotText(text, color)
        trayButton.setAccessibilityLabel("MyBar " + text)
    }
    var followsBrightness: Bool { UserDefaults.standard.object(forKey: "followBrightness") as? Bool ?? true }
    var contentAlpha: CGFloat = 1
    /// Fades icons and text with the screen: full strength from 40% brightness up, never below 60% so they stay readable under a lamp.
    func matchScreenBrightness() {
        var alpha: CGFloat = 1
        if followsBrightness, let level = Brightness.get() { alpha = 0.6 + 0.4 * min(CGFloat(level) / 0.4, 1) }
        guard abs(alpha - contentAlpha) > 0.005 else { return }
        contentAlpha = alpha
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            for view in Array(buttons.values) + [clockBox, appRow, trayButton, slider] as [NSView] { view.animator().alphaValue = alpha }
        }
    }
    @objc func toggleFollowBrightness() {
        UserDefaults.standard.set(!followsBrightness, forKey: "followBrightness")
        matchScreenBrightness()
    }
    func hint(_ text: String) {
        hintUntil = Date().addingTimeInterval(1.2)
        setTitle("track", text)
    }

    // MARK: Actions

    var volumeName: String { L("音量", "Volume") }
    var brightnessName: String { L("亮度", "Brightness") }
    func cannotSet(_ name: String) -> String { L("\(name)無法調整", "Can't set \(name.lowercased())") }
    func step(_ name: String, _ current: Float?, _ delta: Float, _ apply: (Float) -> Bool) {
        guard !sliding else { return }
        closeSlider()
        guard let current else { hint(cannotSet(name)); return }
        let target = min(max(current + delta, 0), 1)
        hint(apply(target) ? "\(name) \(Int((target * 100).rounded()))%" : cannotSet(name))
        matchScreenBrightness()
    }
    @objc func volumeDown() { step(volumeName, Volume.get(), -1 / 16, Volume.set) }
    @objc func volumeUp() { Volume.unmute(); step(volumeName, Volume.get(), 1 / 16, Volume.set) }
    @objc func brightnessDown() { step(brightnessName, Brightness.get(), -1 / 32, Brightness.set) }
    @objc func brightnessUp() { step(brightnessName, Brightness.get(), 1 / 32, Brightness.set) }

    @objc func screenshot() { run("/usr/bin/open", ["-b", "com.apple.screenshot.launcher"]) }
    @objc func sleepMac(_ g: NSGestureRecognizer) { if g.state == .began { run("/usr/bin/pmset", ["sleepnow"]) } }

    @objc func playPause() { control(.toggle) }
    /// Swiping left over the title plays the next song, right the previous one, like turning pages.
    @objc func swipeTrack(_ g: NSPanGestureRecognizer) {
        swipeOnce(g) { left in control(left ? .next : .previous) }
    }
    /// Calls back once per swipe, as soon as the finger has clearly moved.
    func swipeOnce(_ g: NSPanGestureRecognizer, _ action: (_ left: Bool) -> Void) {
        let x = g.location(in: nil).x
        switch g.state {
        case .began: swipeStart = x; swiped = false
        case .changed where !swiped && abs(x - swipeStart) >= 25:
            swiped = true
            action(x < swipeStart)
        case .ended, .cancelled, .failed: DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.swiped = false }
        default: break
        }
    }
    // MARK: Clock and pomodoro

    func setUpClock() {
        let button = NSButton(title: "", target: self, action: #selector(tapClock))
        button.isBordered = false
        button.setAccessibilityLabel(L("時鐘與番茄鐘", "Clock and pomodoro timer"))
        for view in [button, clock, pomodoroView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            clockBox.addSubview(view)
            if view !== clock { view.leadingAnchor.constraint(equalTo: clockBox.leadingAnchor).isActive = true }
            view.trailingAnchor.constraint(equalTo: clockBox.trailingAnchor).isActive = true
            view.centerYAnchor.constraint(equalTo: clockBox.centerYAnchor).isActive = true
            if view !== clock { view.heightAnchor.constraint(equalToConstant: 30).isActive = true }
        }
        clockBox.heightAnchor.constraint(equalToConstant: 30).isActive = true
        pomodoroView.style = PomodoroView.Style(rawValue: UserDefaults.standard.string(forKey: "pomodoroStyle") ?? "") ?? .ring
        showsPomodoro = false
        let given = UserDefaults.standard // these three are only given at launch
        let end = Date(timeIntervalSince1970: given.double(forKey: "pomodoroEnd")), finished = given.integer(forKey: "pomodoroFinished")
        if end > Date() || finished > 0 {
            pomodoro.resume(until: end, resting: given.bool(forKey: "pomodoroResting"), finished: finished)
            showsPomodoro = true
            DispatchQueue.main.async { self.pomodoroChanged() }
        }
        onSwipe(clockBox, #selector(swipeClock))
        onLongPress(clockBox, #selector(holdClock))
    }
    /// As wide as the wider of the two, so that swiping never moves the keys beside it.
    func fitClock() {
        clockLabelWidth.constant = clockTextWidth
        clockLabelWidth.isActive = true
        clockWidth.constant = max(clockTextWidth, pomodoroView.widthNeeded)
        clockWidth.isActive = true
    }
    @objc func swipeClock(_ g: NSPanGestureRecognizer) { swipeOnce(g) { _ in showsPomodoro.toggle() } }
    /// Pauses and resumes; starting takes a long press. Lifting the finger after a swipe or a long press must not count as a tap.
    @objc func tapClock() {
        guard showsPomodoro, !swiped, !clockHeld, pomodoro.state != .idle else { return }
        flashUntil = .distantPast
        pomodoro.toggle()
        pomodoroChanged()
    }
    @objc func holdClock(_ g: NSGestureRecognizer) {
        switch g.state {
        case .began:
            guard !swiped else { return }
            clockHeld = true
            guard showsPomodoro else { sleepMac(g); return }
            flashUntil = .distantPast
            if pomodoro.state == .idle { pomodoro.toggle() } else { pomodoro.reset() }
            pomodoroChanged()
        case .ended, .cancelled, .failed: DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.clockHeld = false }
        default: break
        }
    }
    /// Redraws, and keeps the half-second timer going only while something moves.
    func pomodoroChanged() {
        let flashing = Date() < flashUntil, active = pomodoro.state == .running || flashing
        pomodoroView.flashing = flashing
        pomodoroView.needsDisplay = true
        updateSlot()
        if active, pomodoroTimer == nil {
            pomodoroTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.pomodoroTick() }
            pomodoroTimer?.tolerance = 0.05
            pomodoroActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Pomodoro")
        } else if !active, pomodoroTimer != nil {
            pomodoroTimer?.invalidate()
            pomodoroTimer = nil
            pomodoroActivity.map(ProcessInfo.processInfo.endActivity)
            pomodoroActivity = nil
        }
    }
    func pomodoroTick() {
        if let event = pomodoro.tick(), event != .missed {
            NSSound(named: event == .focusEnded ? "Glass" : "Ping")?.play()
            showsPomodoro = true
            flashUntil = Date().addingTimeInterval(4)
        }
        pomodoroChanged()
    }
    @objc func chooseStyle(_ sender: NSMenuItem) {
        guard let style = (sender.representedObject as? String).flatMap(PomodoroView.Style.init) else { return }
        UserDefaults.standard.set(style.rawValue, forKey: "pomodoroStyle")
        pomodoroView.style = style
        showsPomodoro = true
    }

    @objc func openPlayer() {
        guard !swiped else { return }
        switch Media.destination(for: trackApp) {
        case .app(let id): run("/usr/bin/open", ["-b", id])
        case .safariTab: Media.showSafariTab(trackTitle)
        case .none: break
        }
    }
    func control(_ command: Media.Command) {
        if !Media.send(command) { hint(L("無法控制播放", "Can't control playback")) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.readTrack() }
    }
    @objc func playerChanged(_: Notification) { playbackChanged() }
    /// Playback started, stopped or moved to another app: look closely for a few seconds, as the title can arrive late.
    func playbackChanged() {
        quickUntil = Date().addingTimeInterval(6)
        lastRead = .distantPast
    }
    /// Reading the title starts a helper program, so do it only when it can have changed: just after macOS reports a
    /// playback change, every 5 s while a title shows, and otherwise every 30 s if the Mac is making sound.
    func readTrackIfDue() {
        let quick = Date() < quickUntil
        guard Date().timeIntervalSince(lastRead) > (quick ? 2 : track.isEmpty ? 30 : 5) else { return }
        if quick || !track.isEmpty || isSoundPlaying() { readTrack() } else { lastRead = Date() }
    }
    func readTrack() {
        guard !readingTrack else { return }
        readingTrack = true
        lastRead = Date()
        Media.readTrack { [weak self] text, title, app in
            self?.readingTrack = false
            self?.track = text
            self?.trackTitle = title
            self?.trackApp = app
            self?.refresh()
        }
    }

    // MARK: Menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: L("自訂 App 捷徑", "App Shortcuts"), action: nil, keyEquivalent: "").submenu = appListMenu(.shortcuts)
        menu.addItem(withTitle: L("自訂使用原生 Touch Bar 的 App", "Apps with Their Own Touch Bar"), action: nil, keyEquivalent: "").submenu = appListMenu(.native)
        let always = menu.addItem(withTitle: L("所有 App 都用原生 Touch Bar", "Use Built-in Touch Bar in All Apps"), action: #selector(toggleAlways), keyEquivalent: "")
        always.target = self
        always.state = alwaysNative ? .on : .off
        let styles = NSMenu()
        for style in PomodoroView.Style.allCases {
            let item = styles.addItem(withTitle: style.name, action: #selector(chooseStyle), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = pomodoroView.style == style ? .on : .off
        }
        menu.addItem(withTitle: L("番茄鐘樣式", "Pomodoro Style"), action: nil, keyEquivalent: "").submenu = styles
        menu.addItem(.separator())
        let follow = menu.addItem(withTitle: L("圖示與文字跟隨螢幕亮度", "Match Screen Brightness"), action: #selector(toggleFollowBrightness), keyEquivalent: "")
        follow.target = self
        follow.state = followsBrightness ? .on : .off
        let login = menu.addItem(withTitle: L("登入時自動開啟", "Open at Login"), action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: L("結束 MyBar", "Quit MyBar"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    func appName(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }

    enum AppList { case shortcuts, native }
    /// What a menu item acts on: one list and, for some commands, one app in it.
    final class Target: NSObject {
        let list: AppList, id: String?
        init(_ list: AppList, _ id: String?) { self.list = list; self.id = id }
    }
    func apps(_ list: AppList) -> [String] { list == .shortcuts ? shortcuts : nativeApps }
    /// Saves a list and applies it at once; nil goes back to the default list.
    func setApps(_ list: AppList, _ ids: [String]?) {
        let key = list == .shortcuts ? "shortcuts" : "nativeApps"
        if let ids { UserDefaults.standard.set(ids, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        if list == .shortcuts { rebuildShortcuts() } else { follow(NSWorkspace.shared.frontmostApplication) }
    }

    /// One entry per app with its own commands, then the commands for adding apps.
    func appListMenu(_ list: AppList) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let ids = apps(list)
        func add(_ title: String, _ action: Selector, to menu: NSMenu, id: String? = nil, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = Target(list, id)
            item.isEnabled = enabled
        }
        for (i, id) in ids.enumerated() {
            let item = menu.addItem(withTitle: appName(id), action: nil, keyEquivalent: "")
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            let actions = NSMenu()
            actions.autoenablesItems = false
            if list == .shortcuts {
                add(L("往左移", "Move Left"), #selector(moveAppLeft), to: actions, id: id, enabled: i > 0)
                add(L("往右移", "Move Right"), #selector(moveAppRight), to: actions, id: id, enabled: i < ids.count - 1)
                actions.addItem(.separator())
            }
            add(L("移除", "Remove"), #selector(removeApp), to: actions, id: id)
            item.submenu = actions
        }
        if !ids.isEmpty { menu.addItem(.separator()) }
        let room = list == .native || ids.count < Self.maxShortcuts
        add(room ? L("加入 App…", "Add App…") : L("加入 App…（最多 \(Self.maxShortcuts) 個）", "Add App… (\(Self.maxShortcuts) at most)"), #selector(chooseApps), to: menu, enabled: room)
        if room, let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
           id != Bundle.main.bundleIdentifier, !ids.contains(id) {
            add(L("加入目前的「\(front.localizedName ?? id)」", "Add Current App “\(front.localizedName ?? id)”"), #selector(addCurrentApp), to: menu, id: id)
        }
        menu.addItem(.separator())
        add(L("還原預設", "Restore Defaults"), #selector(resetApps), to: menu)
        return menu
    }
    func moveApp(_ sender: NSMenuItem, by offset: Int) {
        guard let t = sender.representedObject as? Target, let id = t.id else { return }
        var ids = apps(t.list)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + offset) else { return }
        ids.swapAt(i, i + offset)
        setApps(t.list, ids)
    }
    @objc func moveAppLeft(_ sender: NSMenuItem) { moveApp(sender, by: -1) }
    @objc func moveAppRight(_ sender: NSMenuItem) { moveApp(sender, by: 1) }
    @objc func removeApp(_ sender: NSMenuItem) {
        if let t = sender.representedObject as? Target { setApps(t.list, apps(t.list).filter { $0 != t.id }) }
    }
    @objc func resetApps(_ sender: NSMenuItem) {
        if let t = sender.representedObject as? Target { setApps(t.list, nil) }
    }
    @objc func addCurrentApp(_ sender: NSMenuItem) {
        if let t = sender.representedObject as? Target, let id = t.id { addApps([id], to: t.list) }
    }
    func addApps(_ new: [String], to list: AppList) {
        var ids = apps(list)
        for id in new where !ids.contains(id) { ids.append(id) }
        if list == .shortcuts, ids.count > Self.maxShortcuts {
            ids = Array(ids.prefix(Self.maxShortcuts))
            hint(L("最多 \(Self.maxShortcuts) 個 App", "\(Self.maxShortcuts) apps at most"))
        }
        setApps(list, ids)
    }
    @objc func chooseApps(_ sender: NSMenuItem) {
        guard let list = (sender.representedObject as? Target)?.list else { return }
        appPanel?.cancel(nil)
        let panel = NSOpenPanel()
        panel.message = (list == .shortcuts ? L("選擇要放在 Touch Bar 的 App", "Choose apps to put on the Touch Bar")
                                             : L("選擇要使用原生 Touch Bar 的 App", "Choose apps that keep their own Touch Bar"))
            + L("（按住 ⌘ 可多選）", " (hold ⌘ to select several)")
        panel.prompt = L("加入", "Add")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        appPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            if self?.appPanel === panel { self?.appPanel = nil }
            if response == .OK { self?.addApps(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }, to: list) }
        }
    }
    @objc func toggleAlways() {
        alwaysNative.toggle()
        follow(NSWorkspace.shared.frontmostApplication)
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    // MARK: Self-test: clicks the real buttons, records the effect, then restores the old values.

    /// Drives the real menu commands, then puts the saved lists back.
    func menuTest(_ path: String) {
        let saved: [(AppList, [String]?)] = [(.shortcuts, UserDefaults.standard.stringArray(forKey: "shortcuts")), (.native, UserDefaults.standard.stringArray(forKey: "nativeApps"))]
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append("\(name): \(ok ? "PASS" : "FAIL")") }
        func pick(_ list: String, _ app: String, _ command: String) {
            let top = NSMenu(); menuNeedsUpdate(top)
            let sub = top.item(withTitle: list)!.submenu!
            let target = app.isEmpty ? sub : sub.items.first { $0.title.contains(app) }!.submenu!
            target.performActionForItem(at: target.indexOfItem(withTitle: command))
        }
        var icons: [String] { appRow.arrangedSubviews.compactMap { $0.identifier?.rawValue } }
        lines.append("language: \(L("中文", "English"))")
        let a = L("自訂 App 捷徑", "App Shortcuts"), n = L("自訂使用原生 Touch Bar 的 App", "Apps with Their Own Touch Bar")
        pick(n, "", L("還原預設", "Restore Defaults")); let nativeBase = nativeApps
        pick(a, "", L("還原預設", "Restore Defaults")); let base = shortcuts
        pick(a, "Notion", L("往左移", "Move Left")); check("shortcut left", shortcuts == [base[1], base[0]] + base[2...] && icons == shortcuts)
        pick(a, "Notion", L("往右移", "Move Right")); check("shortcut right", shortcuts == base && icons == base)
        pick(a, "LINE", L("移除", "Remove")); check("shortcut remove", shortcuts == base.filter { $0 != base[3] } && icons == shortcuts)
        addApps(["com.apple.Music", "com.apple.mail", "com.apple.iCal", "com.apple.Notes", "com.apple.Maps"], to: .shortcuts)
        check("shortcut limit", shortcuts.count == 8 && icons == shortcuts)
        check("native untouched by shortcuts", nativeApps == nativeBase)
        pick(n, "Excel", L("移除", "Remove")); check("native remove", nativeApps == [nativeBase[0], nativeBase[2]])
        addApps(["com.apple.Safari", "com.apple.Safari"], to: .native); check("native add once", nativeApps == [nativeBase[0], nativeBase[2], "com.apple.Safari"])
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier {
            setApps(.native, [id]); check("bar yields to front app", !shown)
            setApps(.native, []); check("bar returns", shown)
            pick(n, "", L("加入目前的「\(front.localizedName ?? id)」", "Add Current App “\(front.localizedName ?? id)”")); check("native add current", nativeApps == [id] && !shown)
        }
        pick(n, "", L("加入 App…", "Add App…"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            check("native picker opens", appPanel?.isVisible == true)
            appPanel?.cancel(nil)
            for (list, ids) in saved { setApps(list, ids) }
            check("restored", UserDefaults.standard.stringArray(forKey: "shortcuts") == saved[0].1 && UserDefaults.standard.stringArray(forKey: "nativeApps") == saved[1].1)
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
    /// Feeds the real gesture handler made-up finger positions, then restores the old levels.
    final class FakePan: NSPanGestureRecognizer {
        var fakeState = NSGestureRecognizer.State.possible, window = CGFloat(0), local = CGFloat(0)
        override var state: NSGestureRecognizer.State { get { fakeState } set { fakeState = newValue } }
        override func location(in view: NSView?) -> NSPoint { NSPoint(x: view == nil ? window : local, y: 15) }
        override func translation(in _: NSView?) -> NSPoint { .zero }
    }
    func slideTest(_ dir: String) {
        guard let oldB = Brightness.get(), let oldV = Volume.get() else { return }
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { lines.append("\(name): \(ok ? "PASS" : "FAIL") \(detail)") }
        func shot(_ name: String) { run("/usr/sbin/screencapture", ["-x", "-b", "\(dir)/slide_\(name).png"]) }
        let pan = FakePan()
        func send(_ s: NSGestureRecognizer.State, _ x: CGFloat, local: CGFloat = 0) { pan.fakeState = s; pan.window = x; pan.local = local; slide(pan) }
        func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        at(1) { Brightness.set(0.5); Volume.set(0.3); send(.began, 700, local: 20) }
        at(1.4) { [self] in
            let track = slider.trackLength
            send(.changed, 700 + track * 0.2)
            check("swipe raises brightness", abs((Brightness.get() ?? 0) - 0.7) < 0.02, "\(Brightness.get() ?? -1), track \(track) pt")
            check("volume untouched", abs((Volume.get() ?? 0) - 0.3) < 0.01)
            send(.changed, 700 + track * 0.2 + 1)
            check("fine steps", abs((Brightness.get() ?? 0) - 0.7) < 0.03, "1 pt = \(100 / track)%")
            send(.changed, 700 + track * 3); let top = Brightness.get() ?? 0
            send(.changed, 700 + track * 2.9)
            check("turns back at once at the end", top > 0.99 && abs((Brightness.get() ?? 0) - 0.9) < 0.02)
            buttons["dim"]!.performClick(nil); check("no tap while swiping", abs((Brightness.get() ?? 0) - 0.9) < 0.02)
        }
        at(1.9) { shot("brightness") }
        at(2.3) { send(.ended, 0) }
        at(3.8) { [self] in
            check("slider closes", slider.isHidden && controlRow.alphaValue == 1 && controls.bounds.width == Self.controlsWidth, "\(controls.bounds.width)")
            let before = Brightness.get() ?? 0; buttons["dim"]!.performClick(nil)
            check("tap still steps", abs(before - (Brightness.get() ?? 0) - 1 / 32) < 0.01)
            send(.began, 800, local: 130)
        }
        at(4.2) { [self] in send(.changed, 800 - slider.trackLength * 0.1); check("swipe lowers volume", abs((Volume.get() ?? 0) - 0.2) < 0.02, "\(Volume.get() ?? -1)") }
        at(4.6) { shot("volume") }
        at(5) { send(.ended, 0); Brightness.set(oldB); Volume.set(oldV) }
        at(6.6) { [self] in
            shot("closed"); matchScreenBrightness()
            lines.append("restored brightness \(oldB) -> \(Brightness.get() ?? -1), volume \(oldV) -> \(Volume.get() ?? -1)")
        }
        at(7.2) { try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/slide.txt", atomically: true, encoding: .utf8) }
    }
    /// Changes the real screen brightness, lets the timer react, then restores it.
    /// Runs whole sets on a made-up clock, and takes pictures of every style.
    func pomodoroTest(_ dir: String) {
        var lines: [String] = [], clockNow = Calendar.current.startOfDay(for: Date()), started = Date() // the whole test fits in one made-up day
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { lines.append("\(name): \(ok ? "PASS" : "FAIL") \(detail)") }
        let p = pomodoro, saved = pomodoroView.style
        p.now = { clockNow }
        let press = FakePress(); press.fakeState = .began
        func hold() {
            guard showsPomodoro else { return } // on the clock this would put the Mac to sleep
            holdClock(press); clockHeld = false
        }
        func pass(_ seconds: Double) { clockNow += seconds; pomodoroTick() }
        let pan = FakePan()
        func swipe(_ to: CGFloat) {
            pan.fakeState = .began; pan.window = 900; swipeClock(pan)
            pan.fakeState = .changed; pan.window = to; swipeClock(pan); swiped = false
        }
        func shot(_ name: String) { run("/usr/sbin/screencapture", ["-x", "-b", "\(dir)/\(name).png"]) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            tapClock(); check("tap on the clock does nothing", p.state == .idle)
            swipe(850); check("swipe shows the timer", showsPomodoro && clock.isHidden && !pomodoroView.isHidden)
            swipe(950); check("swipe back shows the clock", !showsPomodoro && !clock.isHidden)
            swipe(910); check("small drift stays", !showsPomodoro)
            swipe(850); swiped = true; tapClock(); swiped = false; check("no tap after a swipe", p.state == .idle)
            check("starts at 25:00", p.text == "25:00", p.text)
            tapClock(); check("tap does not start", p.state == .idle)
            hold(); check("hold starts", p.state == .running); pass(61); check("counts down", p.text == "23:59" && p.state == .running, p.text)
            check("slot counts too", trayText == "23:59", trayText)
            tapClock(); pass(100); check("pause holds", p.text == "23:59" && p.state == .paused && pomodoroTimer == nil, p.text)
            swipe(950); tapClock(); check("tap on the clock leaves it paused", p.state == .paused); swipe(850)
            tapClock(); check("tap resumes", p.state == .running && p.text == "23:59", p.text); swipe(950); pass(1439)
            check("focus ends in a running break", p.phase == .rest && p.state == .running && p.done == 1 && p.text == "5:00", p.text)
            check("timer comes back by itself", showsPomodoro && pomodoroView.flashing)
            pass(300); check("break ends and waits", p.phase == .focus && p.state == .idle && p.done == 1 && p.text == "25:00", p.text)
            for _ in 2...4 { hold(); pass(1500); if p.done < 4 { pass(300) } }
            check("four rounds", p.done == 4 && p.phase == .rest); pass(300); check("new set, one line", p.done == 0 && p.sets == 1 && p.phase == .focus)
            hold(); pass(1500 + 3600); check("asleep past the end: no surprise break", p.phase == .focus && p.state == .idle && p.done == 1)
            hold(); pass(10); hold()
            check("hold ends the set", p.state == .idle && p.phase == .focus && p.text == "25:00" && p.done == 0 && p.sets == 0)
            hold(); tapClock(); check("paused", p.state == .paused); hold(); check("hold ends it when paused too", p.state == .idle && p.text == "25:00")
            hold(); pass(1500); check("on a break", p.phase == .rest); hold(); check("hold ends a break", p.state == .idle && p.phase == .focus && p.done == 0)
            holdClock(press); tapClock(); check("lifting the finger after a hold does not pause", p.state == .running); clockHeld = false; hold()
            flashUntil = .distantPast; pomodoroChanged(); check("timer stops when idle", pomodoroTimer == nil)
            hold(); pass(1500); pass(300); hold(); pass(1500); pass(300); hold(); pass(520)
            flashUntil = .distantPast; pomodoroChanged()
        }
        var t = 1.8
        for rest in [false, true] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                if rest { pass(980); pass(100); flashUntil = .distantPast; pomodoroChanged() }
            }
            t += 0.2
            for style in PomodoroView.Style.allCases {
                for off in style == .dots ? [false, true] : [false] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                        pomodoroTimer?.invalidate(); pomodoroView.style = style; pomodoroView.needsDisplay = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.4) { shot("\(rest ? "rest" : "focus")_\(style.rawValue)\(off ? "_off" : "")") }
                    t += 1
                }
            }
        }
        for i in 0..<6 { DispatchQueue.main.asyncAfter(deadline: .now() + t + Double(i) * 0.7) { shot("breath_\(i)") } } // the dots
        t += 4.4
        func quietRounds(_ n: Int) { // straight to the timer, without the sounds
            for _ in 0..<n { if p.state == .idle { p.toggle() }; clockNow += 1500; _ = p.tick(); clockNow += 300; _ = p.tick() }
        }
        for (rounds, name, sets, done) in [(3, "round7", 1, 2), (6, "round13", 3, 0), (3, "round16rest", 3, 4), (4, "round21", 5, 0)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                if p.phase == .rest { clockNow += 300; _ = p.tick() }
                quietRounds(rounds); p.toggle(); clockNow += 520
                if name == "round16rest" { clockNow += 980; _ = p.tick(); clockNow += 100 }
                check("\(name): \(sets) sets and \(done)", p.sets == sets && p.done == done && p.state == .running, "\(p.sets) \(p.done)")
                pomodoroView.style = .dots; pomodoroView.needsDisplay = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.4) { shot(name) }
            t += 0.8
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            let q = Pomodoro(), soon = Date().addingTimeInterval(100)
            q.resume(until: soon, resting: false, finished: 6); check("restart in round 7", q.sets == 1 && q.done == 2 && q.state == .running && q.text == "1:40")
            let w = Pomodoro(); w.resume(until: soon, resting: true, finished: 4); check("restart in the fourth break", w.sets == 0 && w.done == 4 && w.phase == .rest)
            let i = Pomodoro(); i.resume(until: .distantPast, resting: false, finished: 4); check("restart between sets", i.sets == 1 && i.done == 0 && i.state == .idle && i.text == "25:00")
            var time = Calendar.current.startOfDay(for: Date()).addingTimeInterval(20 * 3600)
            let d = Pomodoro(); d.now = { time }
            func finish(_ rounds: Int) { for _ in 0..<rounds { d.toggle(); time += 1500; _ = d.tick(); time += 300; _ = d.tick() } }
            finish(5); time += 600; check("same day keeps the count", !d.startNewDay() && d.sets == 1 && d.done == 1) // 22:40
            time += 70 * 60; d.toggle(); time += 1200 // began at 23:50, now 00:10
            check("a round over midnight goes on", !d.startNewDay() && d.state == .running && d.sets == 1 && d.done == 1 && d.text == "5:00", d.text)
            time += 300; _ = d.tick(); check("and so does its break", !d.startNewDay() && d.phase == .rest && d.done == 2)
            time += 300; _ = d.tick(); check("then the count starts over", d.startNewDay() && d.sets == 0 && d.done == 0 && d.state == .idle)
            finish(1); check("new day counts from one", !d.startNewDay() && d.done == 1)
            time += 86400; d.toggle(); check("starting the next day clears it too", d.done == 0 && d.state == .running)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in // the widest time of day
            pomodoroView.style = .ring; pomodoroView.clockText = "12:48 pm"; fitClock()
            let real = clockTextWidth
            for width in [real, 130] {
                clockTextWidth = width
                for style in PomodoroView.Style.allCases {
                    pomodoroView.style = style
                    showsPomodoro = false; let before = clockWidth.constant
                    showsPomodoro = true
                    check("swiping keeps the width, \(style) at \(width)", before == clockWidth.constant && before >= pomodoroView.widthNeeded, "\(before)")
                }
            }
            clockTextWidth = real; pomodoroView.style = .ring; fitClock()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.4) { shot("wide") }
        t += 1
        for style in [PomodoroView.Style.line, .dots] { // paused, in the narrowest cell
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                if p.state == .running { p.toggle() }
                let real = clockTextWidth
                clockTextWidth = 130; pomodoroView.style = style; fitClock(); clockTextWidth = real
                pomodoroView.needsDisplay = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.4) { shot("paused_\(style.rawValue)") }
            t += 0.8
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in // the real clock and the small slot
            pomodoroTimer?.invalidate(); pomodoroTimer = nil
            p.now = { Date() }; p.reset(); hold(); started = Date(); hide()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 2.8) { shot("slot") }
        t += 3.3
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
            let left = 1500 - Date().timeIntervalSince(started), seconds = Int(ceil(left - 0.1))
            check("runs in real time", p.text == "24:\(seconds - 1440)" && seconds < 1499, "\(p.text) after \(1500 - left)"); // The slot is redrawn every half second, so it may still show the second before.
            check("slot agrees", ["24:\(seconds - 1440)", "24:\(seconds - 1439)"].contains(trayText), trayText)
            show()
            pomodoroView.style = saved
            try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/pomodoro.txt", atomically: true, encoding: .utf8)
        }
    }
    final class FakePress: NSPressGestureRecognizer {
        var fakeState = NSGestureRecognizer.State.possible
        override var state: NSGestureRecognizer.State { get { fakeState } set { fakeState = newValue } }
    }
    /// Swipes the title with made-up fingers. Commands are recorded, not sent, so the music plays on.
    func titleTest(_ path: String) {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append("\(name): \(ok ? "PASS" : "FAIL")") }
        let pan = FakePan()
        func swipe(_ xs: [CGFloat]) -> [Media.Command] {
            Media.recorded = []; swiped = false
            pan.fakeState = .began; pan.window = xs[0]; swipeTrack(pan)
            pan.fakeState = .changed
            for x in xs.dropFirst() { pan.window = x; swipeTrack(pan) }
            return Media.recorded!
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            check("right is previous, once", swipe([200, 215, 230, 300, 150]) == [.previous])
            check("tap blocked after a swipe", swiped)
            check("left is next, once", swipe([200, 170, 120]) == [.next])
            check("small drift is still a tap", swipe([200, 210, 192]).isEmpty && !swiped)
            pan.fakeState = .ended; swipeTrack(pan)
            check("Spotify", Media.destination(for: "com.spotify.client") == .app("com.spotify.client"))
            check("Safari", Media.destination(for: "com.apple.Safari") == .safariTab)
            check("Chrome does nothing", Media.destination(for: "com.google.Chrome") == .none)
            check("unknown does nothing", Media.destination(for: "") == .none)
            let web = "com.apple.Safari.WebApp.00000000-0000-0000-0000-000000000000"
            check("web app opens as an app", Media.destination(for: web) == .app(web))
            check("tap wired", buttons["track"]!.action == #selector(openPlayer))
            check("swipe recognizer attached", buttons["track"]!.gestureRecognizers.contains { $0 is NSPanGestureRecognizer })
            lines.append("playing in: \(trackApp.isEmpty ? "nothing" : trackApp)")
            Media.recorded = nil
            try? (lines.joined(separator: "\n") + "\n\n" + Media.pickTab).write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
    func dimTest(_ dir: String) {
        guard let old = Brightness.get() else { return }
        let hadSetting = UserDefaults.standard.object(forKey: "followBrightness") as? Bool
        var lines: [String] = []
        let steps: [(String, () -> Void)] = [("100%", { Brightness.set(1) }), ("30%", { Brightness.set(0.3) }), ("5%", { Brightness.set(0.05) }),
                                             ("5% switched off", { let m = NSMenu(); self.menuNeedsUpdate(m); m.performActionForItem(at: m.indexOfItem(withTitle: L("圖示與文字跟隨螢幕亮度", "Match Screen Brightness"))) })]
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 2) { step.1() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8 + Double(i) * 2) {
                lines.append("\(step.0): screen \(Brightness.get() ?? -1) alpha \(self.clockBox.alphaValue)")
                run("/usr/sbin/screencapture", ["-x", "-b", "\(dir)/dim\(i).png"])
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 9.5) {
            Brightness.set(old)
            if let hadSetting { UserDefaults.standard.set(hadSetting, forKey: "followBrightness") } else { UserDefaults.standard.removeObject(forKey: "followBrightness") }
            self.matchScreenBrightness()
            lines.append("restored: screen \(old) -> \(Brightness.get() ?? -1), alpha \(self.contentAlpha)")
            try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/dim.txt", atomically: true, encoding: .utf8)
        }
    }
    func shortcutTest(_ path: String) {
        for (i, id) in ["com.apple.Safari", "com.anthropic.claudefordesktop"].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 2) {
                self.appRow.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == id }?.performClick(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let line = "shortcut \(id): front is \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")\n"
                    if let f = FileHandle(forWritingAtPath: path) { f.seekToEndOfFile(); f.write(Data(line.utf8)); try? f.close() }
                }
            }
        }
    }
    func mediaTest() {
        let steps: [() -> Void] = [{ self.buttons["play"]!.performClick(nil) }, { self.buttons["play"]!.performClick(nil) },
                                   { self.control(.next) }, { self.control(.previous) }]
        for (i, step) in steps.enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 1.5, execute: step) }
    }
    func selfTest(_ path: String) {
        var lines = ["accessibility granted: \(AXIsProcessTrusted())"]
        func check(_ name: String, _ up: String, _ down: String, _ get: @escaping () -> Float?, _ set: @escaping (Float) -> Bool) {
            guard let old = get() else { lines.append("\(name): unreadable"); return }
            let start: Float = 0.5
            _ = set(start); usleep(200_000)
            buttons[up]!.performClick(nil); usleep(200_000)
            let raised = get() ?? -1
            buttons[down]!.performClick(nil); usleep(200_000)
            let lowered = get() ?? -1
            _ = set(old); usleep(200_000)
            lines.append("\(name): up \(raised > start + 0.02 ? "PASS" : "FAIL") down \(lowered < raised - 0.02 ? "PASS" : "FAIL") (\(start) -> \(raised) -> \(lowered)), restored \(old) -> \(get() ?? -1)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            check("volume", "loud", "quiet", Volume.get, Volume.set)
            check("brightness", "bright", "dim", Brightness.get, Brightness.set)
            lines.append("clock '\(clock.stringValue)'")
            lines.append("bar visible: \(bar.isVisible); on Touch Bar: " + bar.defaultItemIdentifiers.map(\.rawValue).filter { view(for: $0)?.window != nil }.joined(separator: ","))
            if CommandLine.arguments.contains("--media") { mediaTest() }
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            if CommandLine.arguments.contains("--shortcuts") { shortcutTest(path) }
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
