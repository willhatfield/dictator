import CoreGraphics
import Foundation
import XCTest
@testable import DictatorCore

final class HotkeysTests: XCTestCase {
    private let fn = KeyGestures.fn

    func testHoldStartsBeforeTapWindowAndFinishesOnRelease() {
        var keys = KeyGestures()
        let start = keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1)
        XCTAssertTrue(start.consume)
        XCTAssertEqual(start.actions, [.begin])
        XCTAssertTrue(keys.recording)
        XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: 1.2).actions, [.finish])
        XCTAssertFalse(keys.recording)
        XCTAssertTrue(keys.flagsChanged(fn, flags: [], time: 1.3).actions.isEmpty)
    }

    func testSingleTapDiscardsProvisionalAudioAndExpires() {
        var keys = KeyGestures()
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1).actions, [.begin])
        XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: 1.1).actions, [.discardTap])
        XCTAssertFalse(keys.recording)
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1.5).actions, [.begin])
        XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: 2).actions, [.finish])
    }

    func testHandsFreeSecondTapLocksThirdTapStops() {
        var keys = KeyGestures()
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 0).actions, [.begin])
        XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: 0.08).actions, [.discardTap])
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 0.18).actions, [.begin, .lock])
        XCTAssertTrue(keys.flagsChanged(fn, flags: [], time: 0.24).actions.isEmpty)
        XCTAssertTrue(keys.recording)
        XCTAssertTrue(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 37).actions.isEmpty)
        XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: 37.1).actions, [.finish])
        XCTAssertFalse(keys.recording)
    }

    func testFunctionCombosPassThroughAndDiscardProvisionalAudio() {
        var keys = KeyGestures()
        XCTAssertFalse(keys.flagsChanged(fn, flags: [.maskShift, .maskSecondaryFn], time: 0).consume)
        XCTAssertFalse(keys.flagsChanged(fn, flags: .maskShift, time: 0.02).consume)
        XCTAssertFalse(keys.keyDown(122, flags: .maskSecondaryFn, repeating: false, time: 0.1).consume)
        XCTAssertFalse(keys.recording)
        _ = keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1)
        let chord = keys.keyDown(122, flags: .maskSecondaryFn, repeating: false, time: 1.1)
        XCTAssertFalse(chord.consume)
        XCTAssertEqual(chord.actions, [.discardTap])
        XCTAssertFalse(keys.recording)
        XCTAssertTrue(keys.flagsChanged(fn, flags: [], time: 1.2).actions.isEmpty)
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1.3).actions, [.begin])
        XCTAssertEqual(keys.chord().actions, [.discardTap])
    }

    func testEscapeDoesNotLeakKeyUpAndRemainsOrdinaryAtIdle() {
        var keys = KeyGestures()
        let esc = Shortcut.escape.code
        XCTAssertFalse(keys.keyDown(esc, flags: [], repeating: false, time: 0).consume)
        _ = keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1)
        XCTAssertEqual(keys.keyDown(esc, flags: .maskSecondaryFn, repeating: false, time: 2).actions, [.cancel])
        XCTAssertTrue(keys.release(esc, time: 2.1).consume)
        XCTAssertTrue(keys.flagsChanged(fn, flags: [], time: 2.2).actions.isEmpty)
        XCTAssertFalse(keys.recording)
        keys.processing = true
        XCTAssertEqual(keys.keyDown(esc, flags: [], repeating: false, time: 3).actions, [.cancel])
    }

    func testFallbackWorksWithFnDisabledAndIgnoresAutoRepeat() {
        var keys = KeyGestures()
        keys.config.fnEnabled = false
        keys.config.hold = .controlOptionD
        let hold = keys.config.hold
        XCTAssertFalse(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 0).consume)
        XCTAssertFalse(keys.keyDown(hold.code, flags: .maskAlternate, repeating: false, time: 1).consume)
        XCTAssertEqual(keys.keyDown(hold.code, flags: hold.modifiers, repeating: false, time: 1.1).actions, [.begin])
        let repeatKey = keys.keyDown(hold.code, flags: hold.modifiers, repeating: true, time: 2.1)
        XCTAssertTrue(repeatKey.consume)
        XCTAssertTrue(repeatKey.actions.isEmpty)
        XCTAssertEqual(keys.release(hold.code, time: 2.2).actions, [.finish])
        let paste = keys.config.reinsert
        XCTAssertEqual(keys.keyDown(paste.code, flags: paste.modifiers, repeating: false, time: 3).actions, [.reinsert])
        XCTAssertTrue(keys.release(paste.code, time: 3.1).consume)
    }

    func testFallbackDoubleTapAndInterruption() {
        var keys = KeyGestures()
        let hold = keys.config.hold
        for (index, time) in [1.0, 1.15].enumerated() {
            let down = keys.keyDown(hold.code, flags: hold.modifiers, repeating: false, time: time)
            XCTAssertEqual(down.actions, index == 0 ? [.begin] : [.begin, .lock])
            _ = keys.release(hold.code, time: time + 0.05)
        }
        XCTAssertTrue(keys.recording)
        XCTAssertEqual(keys.interrupted(), [.cancel])
        XCTAssertFalse(keys.recording)
        XCTAssertEqual(keys.interrupted(), [])
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 1.35).actions, [.begin])
    }

    func testRapidRecordingsAndSleepReset() {
        var keys = KeyGestures()
        for index in 0..<100 {
            let t = Double(index) * 0.32
            XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: t).actions, [.begin])
            XCTAssertEqual(keys.flagsChanged(fn, flags: [], time: t + 0.30).actions, [.finish])
        }
        _ = keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 33)
        keys.reset()
        XCTAssertFalse(keys.recording)
        XCTAssertTrue(keys.flagsChanged(fn, flags: [], time: 54).actions.isEmpty)
        XCTAssertEqual(keys.flagsChanged(fn, flags: .maskSecondaryFn, time: 55).actions, [.begin])
    }

    func testConfigurationRoundTripAndConflicts() throws {
        var config = HotkeyConfig()
        config.hold = .controlShiftSpace
        config.cancel = .controlOptionEscape
        XCTAssertTrue(config.isValid)
        XCTAssertEqual(try JSONDecoder().decode(HotkeyConfig.self, from: JSONEncoder().encode(config)), config)
        config.reinsert = config.hold
        XCTAssertFalse(config.isValid)
        config.reinsert = .escape
        XCTAssertFalse(config.isValid)
    }
}
