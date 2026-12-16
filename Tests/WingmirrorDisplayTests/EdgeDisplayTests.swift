import XCTest
import WingmirrorBus
@testable import WingmirrorDisplay

/// The panel driver against a panel in memory. Nothing here reaches the real Edge: the driver is
/// always made with `FakePanel.hardware`, and its saved level lives in a temporary folder.
final class EdgeDisplayTests: XCTestCase {
    let backlight: UInt8 = 0x10
    let contrast: UInt8 = 0x12
    let power: UInt8 = 0xD6

    var panel: FakePanel!
    var edge: EdgeDisplay!
    var folder: URL!
    var saved: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingmirror-display-\(UUID().uuidString)")
        saved = folder.appendingPathComponent("display-state.json")
        panel = try FakePanel()
        edge = EdgeDisplay(savedState: saved, hardware: panel.hardware)
    }

    override func tearDown() {
        // The driver goes first: its queue may still be using the panel.
        edge?.waitUntilIdle()
        edge = nil
        panel = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Looks for the panel and waits for the answer. `start()` does the same and also picks up a
    /// level left on disk, so it is kept for the tests that are about that.
    func find() {
        edge.probe()
        edge.waitUntilIdle()
    }

    @discardableResult
    func apply(_ changes: DisplayChanges, file: StaticString = #filePath, line: UInt = #line) -> DisplayState? {
        do {
            let state = try edge.apply(changes)
            edge.waitUntilIdle()
            return state
        } catch {
            XCTFail("the panel refused \(changes): \(error)", file: file, line: line)
            return nil
        }
    }

    func leave(_ level: Int) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["backlight_before_blank": level]).write(to: saved)
    }

    var levelOnDisk: Int? {
        guard let data = try? Data(contentsOf: saved), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return object["backlight_before_blank"] as? Int
    }

    func unavailableReason() -> String? {
        do {
            _ = try edge.read()
            return nil
        } catch DisplayError.unavailable(let reason) {
            return reason
        } catch {
            return "\(error)"
        }
    }

    // MARK: reading

    func testNothingIsReadOrWrittenBeforeThePanelIsLookedFor() {
        XCTAssertEqual(panel.connectCount, 0, "a launch that does not own the panel must not open it")
        XCTAssertEqual(panel.log, [])
        XCTAssertEqual(unavailableReason(), "the panel has not been read yet")
        XCTAssertThrowsError(try edge.apply(DisplayChanges(brightness: 50)))
    }

    func testReadsTheStateOverDDC() throws {
        find()
        // The values the real panel gave, from ddc-vcp-values.txt.
        let state = try edge.read()
        XCTAssertEqual(state, DisplayState(brightness: 95, contrast: 50, power: "on", preset: 11, sharpness: 2,
                                           maxBrightness: 100, maxContrast: 100, maxSharpness: 4, presets: [1, 2, 4, 5, 6, 8, 11]))
        XCTAssertEqual(panel.writes, [], "reading writes nothing")
    }

    func testReadsBacklightAndContrastOverUSBWhenThereIsNoDDC() throws {
        panel.attach(displayPort: false, usb: true)
        find()
        // From the parameters reply in corsair-hid-exchanges.txt. Nothing but the backlight can be
        // set on this link, so the other limits leave no room to move.
        let state = try edge.read()
        XCTAssertEqual(state, DisplayState(brightness: 95, contrast: 50, power: "on", preset: 0, sharpness: 0,
                                           maxBrightness: 100, maxContrast: 50, maxSharpness: 0, presets: []))
    }

    func testAPanelThatIsNotThereIsReportedAsUnavailable() {
        var changes = 0
        edge.onChange = { changes += 1 }
        find()
        XCTAssertNil(unavailableReason())
        XCTAssertEqual(changes, 1, "the panel turning up is announced")

        panel.attach(displayPort: false, usb: false)
        find()
        XCTAssertEqual(unavailableReason(), "the Xeneon Edge is not answering over DisplayPort or USB")
        XCTAssertThrowsError(try edge.apply(DisplayChanges(brightness: 50)), "nothing is queued for a panel that is away")
        XCTAssertEqual(changes, 2, "and so is it going away")

        panel.attach(displayPort: true, usb: true)
        find()
        XCTAssertNil(unavailableReason())
        XCTAssertEqual(changes, 3)
    }

    func testAReadFailingWhileBlankedKeepsTheLastState() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        let blanked = try edge.read()
        panel.attach(displayPort: false, usb: false)
        find()
        // Forgetting it would take away the page that wakes the panel on a tap.
        XCTAssertEqual(try edge.read(), blanked)
        XCTAssertEqual(blanked.power, "blank")
        XCTAssertEqual(blanked.brightness, 95)
        XCTAssertEqual(levelOnDisk, 95)
    }

    func testABlankedPanelReportsTheLevelItWillComeBackTo() throws {
        find()
        apply(DisplayChanges(power: "standby"))
        XCTAssertEqual(panel.current(backlight), 0)
        find()
        let state = try edge.read()
        XCTAssertEqual(state.brightness, 95, "not the zero the panel now reads")
        XCTAssertEqual(state.power, "standby", "and a later read does not turn standby into blank")
    }

    // MARK: writing

    func testEveryWriteIsHeldToTheMaximumThePanelReported() throws {
        find()
        let state = try XCTUnwrap(apply(DisplayChanges(brightness: 250, contrast: 900, sharpness: 9)))
        XCTAssertEqual(panel.writes, ["10=100", "12=100", "87=4"])
        XCTAssertEqual([state.brightness, state.contrast, state.sharpness], [100, 100, 4], "the state says what was written")

        panel.forget()
        apply(DisplayChanges(brightness: -20, contrast: -1, sharpness: -3))
        XCTAssertEqual(panel.writes, ["10=0", "12=0", "87=0"])
    }

    func testTheMaximumIsThePanelsOwnNotAFixedHundred() {
        panel.report(backlight, current: 40, maximum: 80)
        find()
        apply(DisplayChanges(brightness: 95))
        XCTAssertEqual(panel.writes, ["10=80"])
    }

    func testAPresetThePanelDoesNotListIsNotWritten() throws {
        find()
        let state = try XCTUnwrap(apply(DisplayChanges(preset: 3)))
        XCTAssertEqual(panel.writes, [])
        XCTAssertEqual(state.preset, 11)
        apply(DisplayChanges(preset: 5))
        XCTAssertEqual(panel.writes, ["14=5"])
    }

    func testWritesAreSpacedByTheGapThePanelNeeds() {
        find()
        apply(DisplayChanges(brightness: 60, contrast: 40, sharpness: 1))
        XCTAssertEqual(panel.log.map(\.description), ["10=60", "pause 0.1", "12=40", "pause 0.1", "87=1", "pause 0.1"])
    }

    func testResetWritesThePictureDefaults() throws {
        find()
        apply(DisplayChanges(brightness: 20, contrast: 80, preset: 2, sharpness: 0))
        panel.forget()
        let state = try edge.reset()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, ["10=95", "12=50", "14=11", "87=4"])
        XCTAssertEqual(state.power, "on")
    }

    func testOnlyTheCodesTheDriverKnowsAreEverWritten() throws {
        // Everything the driver can be asked to do, including a start that relights the panel.
        try leave(70)
        edge.start()
        edge.waitUntilIdle()
        apply(DisplayChanges(brightness: 30, contrast: 60, preset: 4, sharpness: 3))
        apply(DisplayChanges(power: "blank"))
        apply(DisplayChanges(brightness: 45))
        apply(DisplayChanges(power: "on"))
        apply(DisplayChanges(power: "standby"))
        apply(DisplayChanges(power: "on"))
        _ = try edge.reset()
        apply(DisplayChanges(power: "standby"))
        edge.shutdown()

        let written = Set(panel.codesWritten)
        XCTAssertEqual(written, [0x10, 0x12, 0x14, 0x87, 0xD6])
        XCTAssertFalse(written.contains(0x60), "the input source is never written")
        XCTAssertTrue(written.isDisjoint(with: [0x16, 0x18, 0x1A]), "nor is colour gain")
    }

    func testTheCodesTheDriverKnowsAreOnesThePanelListed() throws {
        let listed = try Fixtures.capabilities()
        XCTAssertEqual(listed.count, 28, "every code in the vcp list of ddc-capabilities.txt, and none of the values nested in it")
        let known = Set(DDC.Code.allCases.map(\.rawValue))
        XCTAssertEqual(known, [0x10, 0x12, 0x14, 0x87, 0xD6])
        XCTAssertTrue(known.isSubset(of: listed.keys))
        XCTAssertNil(DDC.Code(rawValue: 0x60), "there is no way to name the input source to the link")
        // The values written for power, and the presets offered, are ones the panel listed too.
        XCTAssertEqual(listed[0xD6], [1, 4, 5])
        XCTAssertEqual(listed[0x14], StubDisplay.defaults.presets)
        XCTAssertTrue(listed[0x14]!.contains(try XCTUnwrap(EdgeDisplay.pictureDefaults.preset)))
    }

    func testAStaleLinkIsReplacedWhenAWriteFails() {
        find()
        let before = panel.connectCount
        // Pulled out and put back between two looks: the link the driver holds goes nowhere.
        panel.replug()
        apply(DisplayChanges(contrast: 30))
        XCTAssertEqual(panel.writes, ["12=30"])
        XCTAssertEqual(panel.connectCount, before + 1)
    }

    func testOnlyTheBacklightGoesOverUSB() throws {
        panel.attach(displayPort: false, usb: true)
        find()
        apply(DisplayChanges(brightness: 40, contrast: 20, preset: 5, sharpness: 2))
        XCTAssertEqual(panel.writes, ["usb=40"])

        // Both ways of going dark are the backlight at zero on this link.
        panel.forget()
        apply(DisplayChanges(power: "standby"))
        XCTAssertEqual(panel.writes, ["usb=0"])
        XCTAssertEqual(levelOnDisk, 40)
        panel.forget()
        let state = try XCTUnwrap(apply(DisplayChanges(power: "on")))
        XCTAssertEqual(panel.writes, ["usb=40"])
        XCTAssertEqual(state.power, "on")
        XCTAssertNil(levelOnDisk)
    }

    func testTheUSBChannelTakesTheBacklightWhenDDCRefusesIt() {
        find()
        panel.refuse([backlight])
        apply(DisplayChanges(brightness: 35))
        XCTAssertEqual(panel.writes, ["10=35 refused", "10=35 refused", "usb=35"])
    }

    // MARK: blank and standby

    func testBlankTurnsTheBacklightOffAndWakeBringsTheLevelBack() throws {
        find()
        let blanked = try XCTUnwrap(apply(DisplayChanges(power: "blank")))
        XCTAssertEqual(blanked.power, "blank")
        XCTAssertEqual(blanked.brightness, 95, "the level to come back to")
        // The panel stays awake, so that a touch can reach the app.
        XCTAssertEqual(panel.writes, ["D6=1", "10=0"])
        XCTAssertEqual(levelOnDisk, 95)
        XCTAssertEqual(try edge.read().power, "blank")

        panel.forget()
        let woken = try XCTUnwrap(apply(DisplayChanges(power: "on")))
        XCTAssertEqual(panel.writes, ["D6=1", "10=95"])
        XCTAssertEqual(woken.power, "on")
        XCTAssertEqual(try edge.read(), woken)
        XCTAssertEqual(panel.current(backlight), 95)
        XCTAssertNil(levelOnDisk, "nothing is left to relight")
    }

    func testTheLevelIsOnDiskBeforeTheBacklightGoesOut() {
        find()
        var onDiskAtZero: Int?
        panel.onWrite { [unowned self] code, value in
            if code == self.backlight, value == 0 { onDiskAtZero = self.levelOnDisk }
        }
        apply(DisplayChanges(power: "blank"))
        XCTAssertEqual(onDiskAtZero, 95, "a crash right after the write must still leave the level to restore")
    }

    func testBlankDuringAnotherWriteHasARecoveryFileAtTheMomentOfBlanking() throws {
        find()
        var atZero: Int?
        panel.onWrite { [unowned self] code, value in
            if code == self.contrast {
                do { _ = try self.edge.apply(DisplayChanges(brightness: 72, power: "standby")) }
                catch { XCTFail("could not queue standby: \(error)") }
            }
            if code == self.backlight, value == 0 { atZero = self.levelOnDisk }
        }
        apply(DisplayChanges(contrast: 40))
        XCTAssertEqual(atZero, 72)
        XCTAssertEqual(panel.writes, ["12=40", "10=0", "D6=4"])
        XCTAssertEqual(try edge.read().power, "standby")
    }

    func testQuickBlankAndWakeDuringAnotherWriteLeavesNoLateFile() throws {
        find()
        panel.onWrite { [unowned self] code, _ in
            guard code == self.contrast else { return }
            do {
                _ = try self.edge.apply(DisplayChanges(power: "blank"))
                _ = try self.edge.apply(DisplayChanges(power: "on"))
            } catch { XCTFail("could not queue a blank and wake: \(error)") }
        }
        apply(DisplayChanges(contrast: 40))
        edge.waitUntilIdle()
        XCTAssertEqual(try edge.read().power, "on")
        XCTAssertEqual(panel.current(backlight), 95)
        XCTAssertNil(levelOnDisk)
    }

    func testBlankAndStandbyFailWithoutChangingAnythingWhenSavingIsImpossible() throws {
        find()
        let before = try edge.read()
        try Data("a file where the folder should be".utf8).write(to: folder)
        for power in ["blank", "standby"] {
            XCTAssertThrowsError(try edge.apply(DisplayChanges(brightness: 62, contrast: 10, power: power))) { error in
                guard case DisplayError.recoveryUnavailable = error else { return XCTFail("wrong error: \(error)") }
            }
            edge.waitUntilIdle()
            XCTAssertEqual(try edge.read(), before)
            XCTAssertEqual(panel.writes, [])
        }
        try FileManager.default.removeItem(at: folder)
        apply(DisplayChanges(power: "blank"))
        XCTAssertEqual(levelOnDisk, 95)
        XCTAssertEqual(panel.writes, ["D6=1", "10=0"])
    }

    func testFailedSaveWhileDarkPreservesThePreviousLevelAndAllowsWake() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        let moved = folder.appendingPathExtension("old")
        defer { try? FileManager.default.removeItem(at: moved) }
        try FileManager.default.moveItem(at: folder, to: moved)
        try Data().write(to: folder)
        XCTAssertThrowsError(try edge.apply(DisplayChanges(brightness: 25)))
        XCTAssertEqual(try edge.read().brightness, 95)
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.current(backlight), 95)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: moved, to: folder)
        find()
        XCTAssertNil(levelOnDisk, "the failed cleanup is retried after wake")
    }

    func testShutdownCannotBeFollowedByALateBlankFromTheBus() throws {
        find()
        edge.shutdown()
        XCTAssertThrowsError(try edge.apply(DisplayChanges(power: "blank")))
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, [])
        XCTAssertNil(levelOnDisk)
    }

    func testStandbyIsWrittenLastAndWakingFirst() throws {
        find()
        // Standby after everything else, so the panel is never sent a setting it is asleep for.
        let dark = try XCTUnwrap(apply(DisplayChanges(contrast: 40, power: "standby", sharpness: 1)))
        XCTAssertEqual(panel.writes, ["10=0", "12=40", "87=1", "D6=4"])
        XCTAssertEqual(dark.power, "standby")
        XCTAssertEqual(levelOnDisk, 95)

        // And awake before anything else, for the same reason.
        panel.forget()
        let woken = try XCTUnwrap(apply(DisplayChanges(contrast: 55, power: "on", sharpness: 3)))
        XCTAssertEqual(panel.writes, ["D6=1", "10=95", "12=55", "87=3"])
        XCTAssertEqual(woken.power, "on")
        XCTAssertEqual(woken.brightness, 95)
        XCTAssertNil(levelOnDisk)
    }

    func testGoingFromStandbyToBlankWakesThePanelButKeepsItDark() throws {
        find()
        apply(DisplayChanges(power: "standby"))
        panel.forget()
        let state = try XCTUnwrap(apply(DisplayChanges(power: "blank")))
        XCTAssertEqual(panel.writes, ["D6=1", "10=0"])
        XCTAssertEqual(state.power, "blank")
        XCTAssertEqual(state.brightness, 95)
        XCTAssertEqual(levelOnDisk, 95, "the level from before the standby, not the zero in between")
    }

    func testABrightnessSetWhileBlankedIsRememberedNotWritten() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.forget()
        let state = try XCTUnwrap(apply(DisplayChanges(brightness: 40)))
        XCTAssertEqual(panel.writes, [], "the backlight stays off")
        XCTAssertEqual(state.brightness, 40)
        XCTAssertEqual(levelOnDisk, 40)

        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.writes, ["D6=1", "10=40"])
    }

    func testAWakeWhoseBacklightWriteFailsLeavesThePanelBlanked() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        var changes = 0
        edge.onChange = { changes += 1 }
        panel.refuse([backlight], usb: true)
        panel.forget()

        XCTAssertEqual(apply(DisplayChanges(power: "on"))?.power, "on", "the answer is given before the write is tried")
        let after = try edge.read()
        XCTAssertEqual(after.power, "blank", "still dark, so it can still be woken")
        XCTAssertEqual(after.brightness, 95)
        XCTAssertEqual(levelOnDisk, 95, "the level is kept for the next try")
        XCTAssertEqual(changes, 1, "the page is told the wake did not happen")
        XCTAssertEqual(panel.current(backlight), 0)

        panel.refuse([])
        panel.forget()
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.writes, ["D6=1", "10=95"])
        XCTAssertEqual(try edge.read().power, "on")
        XCTAssertNil(levelOnDisk)
    }

    func testAFailedWakeFromStandbyGoesBackToStandby() throws {
        find()
        apply(DisplayChanges(power: "standby"))
        panel.refuse([backlight, power], usb: true)
        apply(DisplayChanges(power: "on"))
        let after = try edge.read()
        XCTAssertEqual(after.power, "standby")
        XCTAssertEqual(after.brightness, 95)
        XCTAssertEqual(levelOnDisk, 95)
    }

    func testAWakeThatCannotReachThePanelAtAllLeavesItBlanked() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.attach(displayPort: false, usb: false)
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(try edge.read().power, "blank")
        XCTAssertEqual(levelOnDisk, 95)

        panel.attach(displayPort: true, usb: true)
        panel.forget()
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.writes, ["D6=1", "10=95"])
        XCTAssertNil(levelOnDisk)
    }

    func testAWakeIsHeldToAMaximumThatDroppedWhileThePanelWasDark() {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.report(backlight, current: 0, maximum: 80)
        find()
        panel.forget()
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.writes, ["D6=1", "10=80"])
    }

    // MARK: a level left on disk

    func testALevelLeftByARunThatEndedDarkIsRelitAtStart() throws {
        try leave(70)
        panel.report(backlight, current: 0, maximum: 100)
        panel.report(power, current: 4, maximum: 5)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, ["D6=1", "10=70"], "woken first, then lit")
        XCTAssertNil(levelOnDisk)
        let state = try edge.read()
        XCTAssertEqual(state.power, "on")
        XCTAssertEqual(state.brightness, 70)
    }

    func testALevelLeftOnDiskIsHeldToThePanelMaximum() throws {
        try leave(4000)
        panel.report(backlight, current: 0, maximum: 80)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, ["D6=1", "10=80"])
    }

    func testANegativeLevelLeftOnDiskIsWrittenAsZero() throws {
        try leave(-5)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, ["D6=1", "10=0"])
    }

    func testALevelLeftOnDiskIsRelitOverUSBWhenThereIsNoDDC() throws {
        try leave(70)
        panel.attach(displayPort: false, usb: true)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, ["usb=70"])
        XCTAssertNil(levelOnDisk)
    }

    func testTheFileIsKeptUntilThePanelHasTakenTheLevel() throws {
        try leave(70)
        panel.attach(displayPort: false, usb: false)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, [], "no level is written to a panel that has not said what its maximum is")
        XCTAssertEqual(levelOnDisk, 70)

        // Answering, but not taking the backlight: still not done.
        panel.attach(displayPort: true, usb: true)
        panel.refuse([backlight], usb: true)
        find()
        XCTAssertEqual(levelOnDisk, 70)
        XCTAssertNil(unavailableReason())

        panel.refuse([])
        panel.forget()
        find()
        XCTAssertEqual(panel.writes, ["D6=1", "10=70"])
        XCTAssertNil(levelOnDisk)

        // And once it is done it is not done again.
        panel.forget()
        find()
        XCTAssertEqual(panel.writes, [])
    }

    func testSettingThePanelByHandDropsALevelLeftOnDisk() throws {
        try leave(70)
        panel.refuse([backlight], usb: true)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(levelOnDisk, 70)

        panel.refuse([])
        panel.forget()
        apply(DisplayChanges(brightness: 30))
        XCTAssertNil(levelOnDisk)
        find()
        XCTAssertEqual(panel.writes, ["10=30"], "the old level is not written over the one just chosen")
    }

    func testAnUnsuccessfulManualWakeDuringStartupRecoveryKeepsTheFile() throws {
        try leave(70)
        panel.report(backlight, current: 0, maximum: 100)
        panel.refuse([backlight], usb: true)
        edge.start()
        edge.waitUntilIdle()
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(levelOnDisk, 70)
        XCTAssertEqual(try edge.read().power, "blank")
        panel.refuse([])
        apply(DisplayChanges(power: "on"))
        XCTAssertEqual(panel.current(backlight), 70)
        XCTAssertNil(levelOnDisk)
    }

    func testAFileThatIsNotALevelIsIgnored() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"backlight_before_blank\": \"bright\"}".utf8).write(to: saved)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.writes, [])
    }

    // MARK: quitting

    func testShutdownRelightsABlankedPanel() {
        find()
        apply(DisplayChanges(power: "standby"))
        panel.forget()
        edge.shutdown()
        XCTAssertEqual(panel.writes, ["D6=1", "10=95"])
        XCTAssertNil(levelOnDisk)
    }

    func testShutdownLeavesALitPanelAlone() {
        find()
        apply(DisplayChanges(brightness: 60))
        panel.forget()
        edge.shutdown()
        XCTAssertEqual(panel.writes, [])
    }

    func testShutdownHoldsTheLevelToThePanelMaximum() {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.report(backlight, current: 0, maximum: 80)
        find()
        panel.forget()
        edge.shutdown()
        XCTAssertEqual(panel.writes, ["D6=1", "10=80"])
    }

    func testShutdownKeepsTheFileWhenThePanelCannotBeRelit() {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.attach(displayPort: false, usb: false)
        edge.shutdown()
        XCTAssertEqual(levelOnDisk, 95, "the next start relights it")
    }

    // MARK: a panel that is away

    func testAnUnpluggedPanelIsLookedForLessAndLessOften() {
        panel.attach(displayPort: false, usb: false)
        find()
        XCTAssertEqual(panel.delays, [2])
        for look in 0..<6 {
            panel.run(look)
            edge.waitUntilIdle()
        }
        XCTAssertEqual(panel.delays, [2, 4, 8, 16, 30, 30, 30], "doubling, and never more than half a minute")

        // Found again: no further look is put off, and the next absence starts from the short wait.
        panel.attach(displayPort: true, usb: true)
        panel.run(6)
        edge.waitUntilIdle()
        XCTAssertNil(unavailableReason())
        XCTAssertEqual(panel.delays.count, 7)

        panel.attach(displayPort: false, usb: false)
        find()
        XCTAssertEqual(panel.delays.last, 2)
        XCTAssertEqual(panel.delays.count, 8)
    }

    func testOnlyOneLookIsWaitingAtATime() {
        panel.attach(displayPort: false, usb: false)
        edge.start()
        edge.waitUntilIdle()
        XCTAssertEqual(panel.delays, [2])
        // Asking by hand replaces the look that was waiting and starts the waits over.
        find()
        XCTAssertEqual(panel.delays, [2, 2])

        let before = panel.connectCount
        panel.run(0)
        edge.waitUntilIdle()
        XCTAssertEqual(panel.connectCount, before, "the look that was replaced does nothing when its time comes")
        XCTAssertEqual(panel.delays, [2, 2])

        panel.run(1)
        edge.waitUntilIdle()
        XCTAssertEqual(panel.delays, [2, 2, 4])
    }

    func testABlankedPanelThatGoesAwayIsStillLookedFor() throws {
        find()
        apply(DisplayChanges(power: "blank"))
        panel.attach(displayPort: false, usb: false)
        find()
        XCTAssertEqual(panel.delays, [2])
        panel.attach(displayPort: true, usb: true)
        panel.run(0)
        edge.waitUntilIdle()
        XCTAssertEqual(try edge.read().power, "blank", "back, and still blanked")
        XCTAssertEqual(panel.delays, [2])
    }

    func testAPanelThatMissesTheFirstReadAfterAWriteIsReadAgain() throws {
        find()
        // Coming out of standby the panel can drop a read; one miss here is every route failing once.
        panel.attach(displayPort: true, usb: false)
        panel.miss(reads: 1)
        apply(DisplayChanges(contrast: 45))
        XCTAssertEqual(panel.pauses, [0.1, 1.2], "the gap after the write, then the wait before the second read")
        XCTAssertEqual(try edge.read().contrast, 45)
    }

    // MARK: the USB reply

    func testReadsBacklightAndContrastFromACapturedReply() throws {
        // 01 0e 00 00 00 1d 32 5f 32 ...: backlight 0x5f, contrast 0x32.
        let reply = try Fixtures.usbReply(to: "params")
        XCTAssertEqual(reply.count, 64)
        let values = try XCTUnwrap(CorsairChannel.parameters(in: reply))
        XCTAssertEqual(values.backlight, 95)
        XCTAssertEqual(values.contrast, 50)
    }

    func testAReplyToAnotherCommandIsNotRead() throws {
        XCTAssertNil(CorsairChannel.parameters(in: try Fixtures.usbReply(to: "version")))
        XCTAssertNil(CorsairChannel.parameters(in: [0x01, 0x0E, 0x00]))
        XCTAssertNil(CorsairChannel.parameters(in: []))
    }
}
