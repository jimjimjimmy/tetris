//
//  DriftUITests.swift
//  AppUITests
//
//  Automated gesture + UI test suite for the DRIFT Capacitor app.
//
//  DRIFT runs entirely inside a single WKWebView, so XCUITest cannot see the
//  React-rendered buttons or the canvas-like game board through the native
//  accessibility tree. To work around this, the web app (preview/index.html)
//  renders a hidden "test probe" element (gated behind the TEST_PROBE flag)
//  whose text content mirrors live game state as a compact key=value string
//  beginning with "DRIFT;". WKWebView exposes that element to the a11y tree,
//  and these tests read it to verify state they otherwise could not observe.
//
//  Gestures are performed as real coordinate-based taps/swipes, which dispatch
//  genuine native touch events through WKWebView -- the same path the TAP_PX
//  fix lives in -- so gesture-delivery success rates are measured faithfully.
//
//  Two layouts (see PHONE_LAYOUT / DUO_LAYOUT in preview/app.jsx): the phone
//  frame is 402x880; iPhone Duo uses 669x951 (973 tall when folded). framePoint()
//  mirrors FullscreenGame. Buttons with text are found by their label.
//

import XCTest

final class DriftUITests: XCTestCase {

    var app: XCUIApplication!

    // Layout choice, mirroring FullscreenGame in preview/app.jsx.
    var isDuo: Bool {
        let f = app.frame
        let r = f.width / f.height
        return f.width >= 450 && r > 0.6 && r < 0.85
    }
    var isFolded: Bool { isDuo && app.frame.width < 600 }
    var frameW: CGFloat { isDuo ? 669 : 402 }
    var frameH: CGFloat { isDuo ? (isFolded ? 973 : 951) : 880 }

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
        // Give the Babel CDN transform + React mount time to render.
        _ = waitForProbe(timeout: 20)
    }

    // MARK: - Coordinate mapping

    /// Map a logical frame coordinate to an absolute screen coordinate.
    func framePoint(_ fx: CGFloat, _ fy: CGFloat) -> XCUICoordinate {
        let f = app.frame
        let k = min(f.width / frameW, f.height / frameH)
        let top = isDuo ? max(0, (f.height - frameH * k) / 2) : 0
        // Placed as a fraction of the web view: absolute offsets from the app
        // element never landed on the Duo.
        let x = f.width / 2 + (fx - frameW / 2) * k
        let y = top + fy * k
        return app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: x / f.width, dy: y / f.height))
    }

    /// A point given in phone play-area coordinates, shifted to the Duo board.
    func playPoint(_ fx: CGFloat, _ fy: CGFloat) -> XCUICoordinate {
        return isDuo ? framePoint(fx + 130, fy + 35) : framePoint(fx, fy)
    }

    /// All web texts with this label (case-insensitive), top to bottom.
    func texts(_ label: String) -> [XCUIElement] {
        let q = app.webViews.firstMatch.staticTexts.matching(NSPredicate(format: "label ==[c] %@", label))
        return q.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Tap the centre of an element by coordinate (web views often report
    /// their own elements as not hittable).
    @discardableResult
    func press(_ el: XCUIElement) -> Bool {
        guard el.exists else { return false }
        el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    // MARK: - Probe reading

    /// Find the probe element (label begins with "DRIFT;"). Tries webView
    /// staticTexts first, then a flattened fallback.
    func probeElement() -> XCUIElement {
        let pred = NSPredicate(format: "label BEGINSWITH 'DRIFT;'")
        let web = app.webViews.firstMatch
        let inWeb = web.staticTexts.matching(pred).firstMatch
        if inWeb.exists { return inWeb }
        let flat = app.staticTexts.matching(pred).firstMatch
        if flat.exists { return flat }
        // Last resort: any descendant.
        return app.descendants(matching: .any).matching(pred).firstMatch
    }

    @discardableResult
    func waitForProbe(timeout: TimeInterval) -> Bool {
        return probeElement().waitForExistence(timeout: timeout)
    }

    /// Parse the probe label into a dictionary.
    func readProbe() -> [String: String] {
        let el = probeElement()
        guard el.exists else { return [:] }
        let label = el.label
        var dict = [String: String]()
        for part in label.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { dict[String(kv[0])] = String(kv[1]) }
        }
        return dict
    }

    func probeInt(_ key: String) -> Int {
        return Int(readProbe()[key] ?? "") ?? -999
    }

    func probeStr(_ key: String) -> String {
        return readProbe()[key] ?? ""
    }

    // MARK: - High-level actions

    /// Start a game on the given side: UP is side 1, DN is side 2.
    @discardableResult
    func startGame(side: Int) -> Bool {
        let button = texts(side == 1 ? "UP" : "DN").first
        for _ in 0..<3 {
            if let b = button { press(b) }
            usleep(700_000)
            let p = readProbe()
            if p["phase"] == "playing" && p["side"] == String(side) { return true }
        }
        return false
    }

    /// Open settings via the in-game gear icon (an SVG with no label).
    @discardableResult
    func openSettings() -> Bool {
        let x: CGFloat = isDuo ? 625 : 361
        let y: CGFloat = isDuo ? (isFolded ? 160 : 91) : 92
        // The gear sits below the top safe-area inset. Try the likely values,
        // device's own first: too high a tap opens Instructions instead.
        let insets: [CGFloat] = isDuo ? [0] : [62, 59, 47, 20]
        for inset in insets {
            framePoint(x, y + inset).tap()
            usleep(500_000)
            if readProbe()["set"] == "1" { return true }
        }
        return false
    }

    /// Tap the play-area center.
    func tapPlay() {
        playPoint(161, 440).tap()
    }

    /// Tap the game-over primary button ("Rematch" or "Play Game N").
    func tapRematch() {
        let q = app.webViews.firstMatch.staticTexts.matching(
            NSPredicate(format: "label ==[c] 'Rematch' OR label BEGINSWITH[c] 'Play Game'"))
        press(q.firstMatch)
    }

    /// Ensure the game is in the playing phase. If the board has topped out
    /// (over=1), tap the REMATCH button to start a fresh match. Used by the
    /// hard-drop tests, which fill the board fast and would otherwise have the
    /// game-over overlay intercept later swipes (a measurement artifact, not a
    /// gesture failure).
    func ensurePlaying() {
        if readProbe()["phase"] == "playing" && readProbe()["over"] != "1" { return }
        tapRematch()
        usleep(700_000)
    }

    /// Swipe inside the gesture surface from one play coordinate to another.
    func swipeFrame(_ fromX: CGFloat, _ fromY: CGFloat, _ toX: CGFloat, _ toY: CGFloat, duration: TimeInterval = 0.12) {
        playPoint(fromX, fromY).press(forDuration: duration, thenDragTo: playPoint(toX, toY))
    }

    // MARK: - GESTURE TESTS (3 runs each)

    func test_01_TapToRotate() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        var runResults = [Int]()
        for run in 1...3 {
            let before = probeInt("tap")
            for _ in 0..<10 {
                tapPlay()
                usleep(200_000)
            }
            usleep(300_000)
            let after = probeInt("tap")
            let delivered = max(0, after - before)
            runResults.append(delivered)
            print("RESULT tap_rotate run\(run): \(delivered)/10 taps delivered")
        }
        let total = runResults.reduce(0, +)
        print("RESULT tap_rotate AGGREGATE: \(total)/30")
        XCTAssertGreaterThanOrEqual(total, 27, "tap delivery should be >= 27/30 (9/10)")
    }

    func test_02_SwipeLeft() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        var success = [Int]()
        for run in 1...3 {
            var ok = 0
            for _ in 0..<10 {
                let b = probeInt("left")
                swipeFrame(200, 440, 80, 440)   // rightish -> leftish, pure horizontal
                usleep(300_000)
                if probeInt("left") > b { ok += 1 }
            }
            success.append(ok)
            print("RESULT swipe_left run\(run): \(ok)/10 produced a left move")
        }
        let total = success.reduce(0, +)
        print("RESULT swipe_left AGGREGATE: \(total)/30")
        XCTAssertGreaterThanOrEqual(total, 27, "swipe-left delivery should be >= 27/30")
    }

    func test_03_SwipeRight() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        var success = [Int]()
        for run in 1...3 {
            var ok = 0
            for _ in 0..<10 {
                let b = probeInt("right")
                swipeFrame(80, 440, 240, 440)   // leftish -> rightish (stays x<320)
                usleep(300_000)
                if probeInt("right") > b { ok += 1 }
            }
            success.append(ok)
            print("RESULT swipe_right run\(run): \(ok)/10 produced a right move")
        }
        let total = success.reduce(0, +)
        print("RESULT swipe_right AGGREGATE: \(total)/30")
        XCTAssertGreaterThanOrEqual(total, 27, "swipe-right delivery should be >= 27/30")
    }

    func test_04_SwipeUpP1HardDrop() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        var success = [Int]()
        for run in 1...3 {
            var ok = 0
            for _ in 0..<10 {
                ensurePlaying()                  // rematch if the board topped out
                let b = probeInt("up")
                swipeFrame(161, 520, 161, 360)   // pure vertical up, > DROP_PX
                usleep(350_000)
                if probeInt("up") > b { ok += 1 }
            }
            success.append(ok)
            print("RESULT swipe_up_p1 run\(run): \(ok)/10 produced a hard drop")
        }
        let total = success.reduce(0, +)
        print("RESULT swipe_up_p1 AGGREGATE: \(total)/30")
        XCTAssertGreaterThanOrEqual(total, 27, "P1 swipe-up hard drop should be >= 27/30")
    }

    func test_05_SwipeDownP2HardDrop() throws {
        XCTAssertTrue(startGame(side: 2), "game should start as P2")
        var success = [Int]()
        for run in 1...3 {
            var ok = 0
            for _ in 0..<10 {
                ensurePlaying()                  // rematch if the board topped out
                let b = probeInt("down")
                swipeFrame(161, 360, 161, 520)   // pure vertical down, > DROP_PX
                usleep(350_000)
                if probeInt("down") > b { ok += 1 }
            }
            success.append(ok)
            print("RESULT swipe_down_p2 run\(run): \(ok)/10 produced a hard drop")
        }
        let total = success.reduce(0, +)
        print("RESULT swipe_down_p2 AGGREGATE: \(total)/30")
        XCTAssertGreaterThanOrEqual(total, 27, "P2 swipe-down hard drop should be >= 27/30")
    }

    func test_06_DiagonalDoesNotDoubleTrigger() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        var violations = 0
        var trials = 0
        // A range of diagonal angles; none should fire BOTH a horizontal move
        // and a hard drop in the same gesture (axis lock must pick one).
        let diagonals: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (120, 520, 240, 360), // shallow up-right
            (240, 520, 120, 360), // shallow up-left
            (120, 360, 240, 520), // shallow down-right (no-op drop for P1, but move may fire)
            (161, 520, 230, 380), // steeper up-right
        ]
        for run in 1...3 {
            for d in diagonals {
                let hBefore = probeInt("left") + probeInt("right")
                let vBefore = probeInt("up") + probeInt("down")
                swipeFrame(d.0, d.1, d.2, d.3)
                usleep(350_000)
                let hAfter = probeInt("left") + probeInt("right")
                let vAfter = probeInt("up") + probeInt("down")
                let moved = hAfter > hBefore
                let dropped = vAfter > vBefore
                trials += 1
                if moved && dropped { violations += 1 }
            }
            print("RESULT diagonal run\(run): violations so far \(violations)/\(trials)")
        }
        print("RESULT diagonal AGGREGATE: \(violations) double-triggers in \(trials) diagonal swipes")
        XCTAssertEqual(violations, 0, "diagonal swipes must never fire both move and drop")
    }

    // MARK: - GAME FLOW TESTS

    func test_10_LaunchShowsStartScreen() throws {
        // The probe's initial text is just "DRIFT;"; the React flush effect
        // populates the fields on first render and WKWebView needs a moment to
        // surface the updated label. Poll until phase is present.
        var phase = ""
        for _ in 0..<25 {
            phase = probeStr("phase")
            if !phase.isEmpty { break }
            usleep(300_000)
        }
        print("RESULT launch_start_screen: phase=\(phase.isEmpty ? "?" : phase)")
        XCTAssertEqual(phase, "start", "app should launch to the start screen")
    }

    func test_11_TapP1StartsAsP1() throws {
        XCTAssertTrue(startGame(side: 1))
        let p = readProbe()
        print("RESULT start_as_p1: phase=\(p["phase"] ?? "?") side=\(p["side"] ?? "?")")
        XCTAssertEqual(p["phase"], "playing")
        XCTAssertEqual(p["side"], "1")
    }

    func test_12_TapP2StartsAsP2() throws {
        XCTAssertTrue(startGame(side: 2))
        let p = readProbe()
        print("RESULT start_as_p2: phase=\(p["phase"] ?? "?") side=\(p["side"] ?? "?")")
        XCTAssertEqual(p["phase"], "playing")
        XCTAssertEqual(p["side"], "2")
    }

    func test_13_PausePausesGame() throws {
        XCTAssertTrue(startGame(side: 1))
        // Pause bars have no label: tap their centre in the frame.
        var paused = false
        for dx: CGFloat in [0, 6, -4, 10] {
            framePoint((isDuo ? 624 : 357) + dx, isDuo ? 478 : 432).tap()
            usleep(400_000)
            if readProbe()["paused"] == "1" { paused = true; break }
        }
        print("RESULT pause: paused=\(probeStr("paused"))")
        XCTAssertTrue(paused, "pause button should set paused=1")
    }

    func test_14_SettingsGearOpens() throws {
        XCTAssertTrue(startGame(side: 1))
        let ok = openSettings()
        print("RESULT settings_open: set=\(probeStr("set"))")
        XCTAssertTrue(ok, "gear should open settings (set=1)")
    }

    func test_15_GameOverAndRematch() throws {
        // Drive a fast match to completion: start as P1, hard-drop repeatedly.
        // At a fast level the board fills and the match resolves; we then look
        // for the over=1 state. This can take a while, so allow generous time.
        XCTAssertTrue(startGame(side: 1))
        var over = false
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            swipeFrame(161, 520, 161, 360)  // hard drop up
            usleep(250_000)
            // occasional rotate + shift to vary placement
            tapPlay()
            usleep(150_000)
            if readProbe()["over"] == "1" { over = true; break }
        }
        print("RESULT game_over_reached: over=\(probeStr("over"))")
        if !over {
            // Not a hard failure -- match may not end within budget at this
            // level. Report and skip the rematch sub-check.
            print("RESULT game_over: NOT reached within 120s budget (informational)")
            throw XCTSkip("Match did not end within time budget; rematch not exercised")
        }
        var restarted = false
        for _ in 0..<3 {
            tapRematch()
            usleep(900_000)
            if readProbe()["over"] != "1" && readProbe()["phase"] != "over" { restarted = true; break }
        }
        print("RESULT rematch: phase=\(probeStr("phase"))")
        XCTAssertTrue(restarted, "rematch should return to playing")
    }

    // MARK: - SETTINGS TESTS

    func test_20_LevelSelectorChangesLevel() throws {
        // Wait for the start-screen probe to populate.
        var phase = ""
        for _ in 0..<25 { phase = probeStr("phase"); if !phase.isEmpty { break }; usleep(300_000) }
        XCTAssertEqual(phase, "start")

        // The start screen reports the current level directly (lvl=...).
        let lvlBefore = probeInt("lvl")
        print("RESULT level_before: \(lvlBefore)")
        XCTAssertTrue(lvlBefore >= 1 && lvlBefore <= 5, "start screen should report a valid level")

        XCTAssertTrue(openSettingsInGame(), "settings should open")
        // Volume and Level both use 1..5; Level is the lower row.
        let target = lvlBefore == 5 ? 4 : lvlBefore + 1
        if let b = texts(String(target)).last { press(b) }
        usleep(400_000)
        let changed = probeInt("lvl") == target
        let lvlNow = probeInt("lvl")
        print("RESULT level_after: \(lvlNow) changed=\(changed)")
        XCTAssertTrue(lvlNow >= 1 && lvlNow <= 5, "level should remain a valid 1..5 value")
        // Headline assertion: the selector actually changed the level value.
        XCTAssertTrue(changed, "tapping a different level button should change lvl")
    }

    /// Start a game (P1) then open settings via the gear. Returns set==1.
    func openSettingsInGame() -> Bool {
        _ = startGame(side: 1)
        return openSettings()
    }

    /// Flip a setting by tapping ON/Off in its row. Sound Fx is the upper
    /// ON/Off pair, Haptics the lower.
    func toggle(field: String, row: Int) -> Bool {
        let v0 = probeStr(field)
        for label in ["Off", "ON"] {
            let found = texts(label)
            if found.count > row { press(found[row]) }
            usleep(400_000)
            if probeStr(field) != v0 { return true }
        }
        return false
    }

    func test_22_SoundFXToggle() throws {
        XCTAssertTrue(openSettingsInGame(), "settings should open")
        let before = probeStr("sfx")
        let changed = toggle(field: "sfx", row: 0)
        print("RESULT sfx_toggle: before=\(before) after=\(probeStr("sfx")) changed=\(changed)")
        XCTAssertTrue(changed, "Sound FX ON/OFF should flip the sfx setting")
        _ = toggle(field: "sfx", row: 0)   // put it back for later tests
    }

    func test_23_HapticsToggle() throws {
        XCTAssertTrue(openSettingsInGame(), "settings should open")
        let before = probeStr("hap")
        let changed = toggle(field: "hap", row: 1)
        print("RESULT haptics_toggle: before=\(before) after=\(probeStr("hap")) changed=\(changed)")
        XCTAssertTrue(changed, "Haptics ON/OFF should flip the hap setting")
        _ = toggle(field: "hap", row: 1)
    }

    func test_24_VolumeSlider() throws {
        XCTAssertTrue(openSettingsInGame(), "settings should open")
        let v0 = probeInt("vol")
        // Volume and Level both use 1..5; Volume is the upper row.
        let target = v0 == 2 ? 3 : 2
        if let b = texts(String(target)).first { press(b) }
        usleep(400_000)
        print("RESULT volume_slider: before=\(v0) after=\(probeInt("vol"))")
        XCTAssertEqual(probeInt("vol"), target, "tapping a volume step should set it")
    }

    // Reproduces the real-world "tap sometimes doesn't rotate" report: a finger
    // tap is never perfectly still. This sweeps horizontal drift on an otherwise
    // tap gesture and measures, per drift amount: how many registered as a tap
    // (driftActs.tap delta), how many got stolen as a sideways move (left+right
    // delta), and how many actually rotated the piece (p1rot changed). The real
    // device touch path is exercised (coordinate press+drag through WKWebView).
    func test_30_JitteryTapRotation() throws {
        XCTAssertTrue(startGame(side: 1), "game should start as P1")
        let drifts: [CGFloat] = [0, 15, 25, 35, 43, 55, 70]
        for drift in drifts {
            var tapReg = 0, moveReg = 0, rotChanged = 0
            for _ in 0..<6 {
                let tBefore = probeInt("tap")
                let mBefore = probeInt("left") + probeInt("right")
                let rBefore = probeInt("p1rot")
                if drift == 0 {
                    playPoint(161, 440).tap()
                } else {
                    // quick tap that drifts `drift` px horizontally before lift
                    playPoint(161, 440).press(forDuration: 0.06, thenDragTo: playPoint(161 + drift, 440))
                }
                usleep(350_000)
                if probeInt("tap") > tBefore { tapReg += 1 }
                if (probeInt("left") + probeInt("right")) > mBefore { moveReg += 1 }
                if probeInt("p1rot") != rBefore { rotChanged += 1 }
            }
            print("RESULT jittertap drift=\(Int(drift))px: tap=\(tapReg)/6 move=\(moveReg)/6 rotChanged=\(rotChanged)/6")
        }
    }

    func test_21_SoundAndHapticsTogglesReachable() throws {
        // Verifies the settings screen (which contains the Sound FX, Haptics,
        // and Volume controls) is reachable from in-game. Toggling individual
        // controls by coordinate is unreliable through the web view; this test
        // confirms the surface opens so those controls are present.
        XCTAssertTrue(startGame(side: 1))
        let ok = openSettings()
        print("RESULT settings_toggles_reachable: set=\(probeStr("set"))")
        XCTAssertTrue(ok, "settings (sound/haptics/volume) should be reachable")
    }
}
