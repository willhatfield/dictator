import AppKit
import CoreGraphics
import Carbon.HIToolbox

/// Virtual key positions. Matching never needs to translate or inspect typed text.
public enum Shortcut: String, CaseIterable, Codable, Sendable {
    case controlOptionSpace, controlShiftSpace, commandShiftSpace
    case controlOptionD, controlShiftD, controlOptionR, controlOptionV, optionShiftV
    case controlOptionEscape, escape, controlOptionZ, controlShiftZ, controlOptionH, controlShiftH

    public var title: String {
        switch self {
        case .controlOptionSpace: "⌃⌥Space"
        case .controlShiftSpace: "⌃⇧Space"
        case .commandShiftSpace: "⌘⇧Space"
        case .controlOptionD: "⌃⌥D"
        case .controlShiftD: "⌃⇧D"
        case .controlOptionR: "⌃⌥R"
        case .controlOptionV: "⌃⌥V"
        case .optionShiftV: "⌥⇧V"
        case .controlOptionEscape: "⌃⌥Esc"
        case .controlOptionZ: "⌃⌥Z"
        case .controlShiftZ: "⌃⇧Z"
        case .controlOptionH: "⌃⌥H"
        case .controlShiftH: "⌃⇧H"
        case .escape: "Esc"
        }
    }

    var code: CGKeyCode {
        switch self {
        case .controlOptionSpace, .controlShiftSpace, .commandShiftSpace: CGKeyCode(kVK_Space)
        case .controlOptionD, .controlShiftD: CGKeyCode(kVK_ANSI_D)
        case .controlOptionR: CGKeyCode(kVK_ANSI_R)
        case .controlOptionZ, .controlShiftZ: CGKeyCode(kVK_ANSI_Z)
        case .controlOptionH, .controlShiftH: CGKeyCode(kVK_ANSI_H)
        case .controlOptionV, .optionShiftV: CGKeyCode(kVK_ANSI_V)
        case .controlOptionEscape, .escape: CGKeyCode(kVK_Escape)
        }
    }

    var modifiers: CGEventFlags {
        switch self {
        case .controlOptionSpace, .controlOptionD, .controlOptionR, .controlOptionV, .controlOptionEscape, .controlOptionZ, .controlOptionH:
            [.maskControl, .maskAlternate]
        case .controlShiftSpace, .controlShiftD, .controlShiftZ, .controlShiftH: [.maskControl, .maskShift]
        case .commandShiftSpace: [.maskCommand, .maskShift]
        case .optionShiftV: [.maskAlternate, .maskShift]
        case .escape: []
        }
    }

    func matches(_ key: CGKeyCode, _ flags: CGEventFlags) -> Bool {
        key == code && flags == modifiers
    }
}

public struct HotkeyConfig: Codable, Sendable, Equatable {
    public var fnEnabled = true
    public var hold: Shortcut = .controlOptionSpace
    public var reinsert: Shortcut = .optionShiftV
    public var cancel: Shortcut = .escape
    private var undoChoice: Shortcut?
    private var handsFreeChoice: Shortcut?
    public var undo: Shortcut {
        get { undoChoice ?? .controlOptionZ }
        set { undoChoice = newValue }
    }
    public var handsFree: Shortcut {
        get { handsFreeChoice ?? .controlOptionH }
        set { handsFreeChoice = newValue }
    }
    public init() {}

    public var isValid: Bool {
        ![hold, reinsert, undo, handsFree].contains(.escape) &&
            Set([hold, reinsert, cancel, undo, handsFree]).count == 5
    }
}

/// Keep the timing and key-up bookkeeping independent of Accessibility and event taps.
struct KeyGestures {
    typealias Action = Hotkeys.Action
    typealias Result = (consume: Bool, actions: [Action])
    static let fn = CGKeyCode(kVK_Function)
    static let modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
    var config = HotkeyConfig()
    var processing = false
    private(set) var held: CGKeyCode?
    private var started: TimeInterval = 0
    private var lastTap: (key: CGKeyCode, time: TimeInterval)?
    private var locked = false
    private var lockingTap = false
    private var consumed = Set<CGKeyCode>()

    var recording: Bool { locked || held != nil }

    mutating func reset() {
        held = nil
        locked = false
        lockingTap = false
        lastTap = nil
        // Keep swallowing repeats and key-up of swallowed key-down events.
    }

    mutating func interrupted() -> [Action] {
        let cancel = recording
        reset()
        consumed.removeAll()
        return cancel ? [.cancel] : []
    }

    /// The physical Fn key is distinct from the Fn flag, which macOS also sets on
    /// unrelated keys such as arrows and F1. Leave those events entirely alone.
    mutating func flagsChanged(_ code: CGKeyCode, flags: CGEventFlags, time: TimeInterval) -> Result {
        let mods = flags.intersection(Self.modifiers)
        if code == Self.fn {
            guard flags.contains(.maskSecondaryFn) else { return release(code, time: time) }
            guard config.fnEnabled, mods.isEmpty, held == nil else { return (false, []) }
            return press(code, time: time)
        }
        if held == Self.fn && !mods.isEmpty { return chord() }
        return (false, [])
    }

    mutating func keyDown(_ code: CGKeyCode, flags: CGEventFlags, repeating: Bool, time: TimeInterval) -> Result {
        if repeating { return (consumed.contains(code), []) }
        let mods = flags.intersection(Self.modifiers)
        if (recording || processing) && (config.cancel.matches(code, mods) ||
            (config.cancel == .escape && code == CGKeyCode(kVK_Escape))) {
            reset()
            consumed.insert(code)
            return (true, [.cancel])
        }
        if held == Self.fn { return chord() }
        if !flags.contains(.maskSecondaryFn), held == nil, config.hold.matches(code, mods) {
            return press(code, time: time)
        }
        lastTap = nil
        if !flags.contains(.maskSecondaryFn), held == nil, config.handsFree.matches(code, mods) {
            consumed.insert(code)
            if locked { reset(); return (true, [.finish]) }
            locked = true
            return (true, [.begin, .lock])
        }
        if !flags.contains(.maskSecondaryFn), !recording, !processing, config.undo.matches(code, mods) {
            consumed.insert(code)
            return (true, [.undo])
        }
        if !flags.contains(.maskSecondaryFn), !recording, config.reinsert.matches(code, mods) {
            consumed.insert(code)
            return (true, [.reinsert])
        }
        return (false, [])
    }

    /// Function-row media keys may arrive as system-defined events.
    mutating func chord() -> Result {
        lastTap = nil
        guard held == Self.fn else { return (false, []) }
        held = nil
        if locked && !lockingTap { return (false, []) }
        reset()
        return (false, [.discardTap])
    }

    private mutating func press(_ code: CGKeyCode, time: TimeInterval) -> Result {
        consumed.insert(code)
        held = code
        started = time
        defer { lastTap = nil }
        if locked { return (true, []) }
        if let tap = lastTap, tap.key == code, (0...0.32).contains(time - tap.time) {
            locked = true
            lockingTap = true
            return (true, [.begin, .lock])
        }
        // Never wait for the tap window before starting the microphone.
        return (true, [.begin])
    }

    mutating func release(_ code: CGKeyCode, time: TimeInterval) -> Result {
        let swallow = consumed.remove(code) != nil
        guard held == code else { return (swallow, []) }
        held = nil
        if lockingTap {
            lockingTap = false
            return (true, [])
        }
        if !locked && time - started < 0.17 {
            lastTap = (code, time)
            return (true, [.discardTap])
        }
        reset()
        return (true, [.finish])
    }
}

@MainActor
public final class Hotkeys {
    public enum Action: Sendable, Equatable { case begin, lock, finish, cancel, discardTap, reinsert, undo, interrupted }

    private let onAction: (Action) -> Void
    private var gestures = KeyGestures()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watching = false
    private var misses = 0
    public var processing: Bool {
        get { gestures.processing }
        set { gestures.processing = newValue }
    }
    public var config: HotkeyConfig {
        get { gestures.config }
        set {
            let updated = newValue.isValid ? newValue : HotkeyConfig()
            guard updated != gestures.config else { return }
            let cancel = gestures.recording
            gestures.reset()
            gestures.config = updated
            if cancel { dispatch([.cancel]) }
        }
    }

    public init(onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
    }

    deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
    }

    @discardableResult
    public func start() -> Bool {
        if let tap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            return CGEvent.tapIsEnabled(tap: tap)
        }
        stop()
        let mask = [CGEventType.keyDown.rawValue, CGEventType.keyUp.rawValue,
                    CGEventType.flagsChanged.rawValue, UInt32(NSEvent.EventType.systemDefined.rawValue)]
            .reduce(CGEventMask(0)) { $0 | (1 << $1) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                // The port is installed only on the main run loop.
                let consume = MainActor.assumeIsolated {
                    let owner = Unmanaged<Hotkeys>.fromOpaque(info).takeUnretainedValue()
                    return owner.consume(type: type, event: event)
                }
                return consume ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    public func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        _ = gestures.interrupted()
        misses = 0
    }

    public func reset() {
        gestures.reset()
        misses = 0
    }

    private func consume(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let stopped = gestures.interrupted()
            if !stopped.isEmpty { dispatch([.interrupted]) }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let result: KeyGestures.Result
        if type.rawValue == NSEvent.EventType.systemDefined.rawValue {
            guard gestures.held == KeyGestures.fn, NSEvent(cgEvent: event)?.subtype.rawValue == 8 else {
                return false
            }
            result = gestures.chord()
        } else {
            let code = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let time = Double(event.timestamp) / 1_000_000_000
            switch type {
            case .flagsChanged: result = gestures.flagsChanged(code, flags: event.flags, time: time)
            case .keyDown:
                result = gestures.keyDown(code, flags: event.flags,
                    repeating: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, time: time)
            case .keyUp: result = gestures.release(code, time: time)
            default: return false
            }
        }
        dispatch(result.actions, stamp: Double(event.timestamp) / 1_000_000_000)
        if gestures.recording && !watching { watchForLostRelease() }
        return result.consume
    }

    public private(set) var eventTime: TimeInterval?
    private func dispatch(_ actions: [Action], stamp: TimeInterval? = nil) {
        guard !actions.isEmpty else { return }
        // Avoid performing AX requests or opening audio hardware in an event tap.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.tap != nil else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.eventTime = stamp.flatMap { (0...10).contains(now - $0) ? $0 : nil }
            actions.forEach(self.onAction)
            self.eventTime = nil
        }
    }

    /// Secure Input, a device unplug, or a disabled tap can hide a key-up.
    /// Check only the actual recording shortcut, and only during recording.
    private func watchForLostRelease() {
        watching = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.watching = false
            guard self.gestures.recording, let tap = self.tap else {
                self.misses = 0
                return
            }
            if IsSecureEventInputEnabled() {
                self.dispatch(self.gestures.interrupted())
                return
            }
            if !CGEvent.tapIsEnabled(tap: tap) {
                self.dispatch(self.gestures.interrupted())
                CGEvent.tapEnable(tap: tap, enable: true)
                return
            }
            if let code = self.gestures.held,
               !CGEventSource.keyState(.hidSystemState, key: code),
               !(code == KeyGestures.fn && CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn)) {
                self.misses += 1
                if self.misses >= 2 {
                    self.misses = 0
                    self.dispatch(self.gestures.interrupted())
                    return
                }
            } else {
                self.misses = 0
            }
            self.watchForLostRelease()
        }
    }
}
