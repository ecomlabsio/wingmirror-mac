import XCTest
@testable import WingmirrorBus

/// Following Claude Code's records for the sessions on the panel, in a folder of the test's own:
/// what is told of a prompt opening and going, and above all what is never told.
final class PromptFollowTests: XCTestCase {
    let session = "11111111-2222-4333-8444-555555555555"
    let other = "99999999-2222-4333-8444-555555555555"
    var folder: URL!
    var world: World!
    var said: Said!

    /// Which processes are running, and what to call when one is said to have gone.
    final class World: @unchecked Sendable {
        private let lock = NSLock()
        private var alive: Set<Int32> = [41234]
        private var watchers: [Int32: [() -> Void]] = [:]
        func isRunning(_ pid: Int32) -> Bool { lock.lock(); defer { lock.unlock() }; return alive.contains(pid) }
        func start(_ pid: Int32) { lock.lock(); alive.insert(pid); lock.unlock() }
        /// The process goes. `noticed` is whether the system says so.
        func end(_ pid: Int32, noticed: Bool = true) {
            lock.lock()
            alive.remove(pid)
            let calls = noticed ? watchers[pid] ?? [] : []
            lock.unlock()
            calls.forEach { $0() }
        }
        func watch(_ pid: Int32, _ queue: DispatchQueue, _ gone: @escaping @Sendable () -> Void) -> () -> Void {
            lock.lock()
            watchers[pid, default: []].append { queue.async(execute: gone) }
            lock.unlock()
            return {}
        }
    }

    /// Everything told, in order.
    final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var told: [(String, PromptWord)] = []
        func add(_ id: String, _ word: PromptWord) { lock.lock(); told.append((id, word)); lock.unlock() }
        var all: [(String, PromptWord)] { lock.lock(); defer { lock.unlock() }; return told }
        var words: [PromptWord] { all.map(\.1) }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wm-follow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        world = World()
        said = Said()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func records(recheck: TimeInterval = 30, confirm: TimeInterval = PromptWatch.confirmSeconds) -> ClaudeSessionRecords {
        let world = world!
        return ClaudeSessionRecords(folder: folder, isRunning: { world.isRunning($0) }, watchExit: { world.watch($0, $1, $2) }, recheckSeconds: recheck, confirmSeconds: confirm)
    }

    func follow(_ records: ClaudeSessionRecords, _ sessions: Set<String>) {
        let said = said!
        records.follow(sessions) { said.add($0, $1) }
    }

    /// A time as a record holds it: to the thousandth of a second.
    func stamp(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000) }

    /// Writes a record over the one that is there, as Claude Code does: the same file, in place.
    func put(_ status: String, _ waitingFor: String? = nil, at moment: Date = Date(), pid: Int32 = 41234, named name: String? = nil, session id: String? = nil) throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: SessionRecordTests.fixture("session-record")) as? [String: Any])
        object["pid"] = pid
        object["sessionId"] = id ?? session
        object["status"] = status
        object["waitingFor"] = waitingFor
        object["statusUpdatedAt"] = (moment.timeIntervalSince1970 * 1000).rounded()
        let file = folder.appendingPathComponent(name ?? "\(pid).json")
        let data = try JSONSerialization.data(withJSONObject: object)
        if FileManager.default.fileExists(atPath: file.path) {
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.close()
        } else {
            try data.write(to: file)
        }
    }

    func asking(at moment: Date = Date(), pid: Int32 = 41234, session id: String? = nil) throws {
        try put("waiting", ClaudeSessionRecord.permissionPrompt, at: moment, pid: pid, session: id)
    }

    /// Waits, for as long as a slow machine may need, until this many things have been told.
    func told(_ count: Int, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let until = Date().addingTimeInterval(10)
        while said.all.count < count, Date() < until { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertGreaterThanOrEqual(said.all.count, count, "told \(said.words) \(message)", file: file, line: line)
    }

    /// Long enough for anything that was going to be told to have been.
    func settle() { Thread.sleep(forTimeInterval: 1.2) }

    // MARK: what is told

    func testASessionAlreadyAskingIsToldAtOnceAndAgainWhenItsPromptGoes() throws {
        let opened = stamp(Date().addingTimeInterval(-900))
        try asking(at: opened)
        let records = records()
        follow(records, [session])
        told(1)
        XCTAssertEqual(said.all.first?.0, session)
        XCTAssertEqual(said.words, [.asking(opened)], "however long ago it opened")

        let went = stamp(Date())
        try put("busy", at: went)
        told(2)
        XCTAssertEqual(said.words.last, .settled(busy: true, at: went))

        // The next prompt, refused: the session is then at rest.
        let again = stamp(Date())
        try asking(at: again)
        told(3)
        try put("idle", at: again.addingTimeInterval(2))
        told(4)
        XCTAssertEqual(said.words.suffix(2), [.asking(again), .settled(busy: false, at: again.addingTimeInterval(2))])
    }

    func testAPromptThatOpensLaterIsToldWhenItOpens() throws {
        try put("busy")
        let records = records()
        follow(records, [session])
        settle()
        XCTAssertTrue(said.all.isEmpty, "nothing of a session that is not asking")
        let opened = stamp(Date())
        try asking(at: opened)
        told(1)
        XCTAssertEqual(said.words, [.asking(opened)])
    }

    func testARecordThatAppearsAfterTheFollowingBeganIsFound() throws {
        let records = records()
        follow(records, [session])
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(records.cost.records, 0)
        let opened = stamp(Date())
        try asking(at: opened)
        told(1, "the folder changing is noticed")
        XCTAssertEqual(said.words, [.asking(opened)])
    }

    func testLookingAgainTellsOfAnOpenPromptAgain() throws {
        let opened = stamp(Date())
        try asking(at: opened)
        let records = records()
        follow(records, [session])
        told(1)
        records.look(session)
        told(2)
        XCTAssertEqual(said.words, [.asking(opened), .asking(opened)])
        // And says nothing of one that is not asking.
        try put("busy")
        told(3)
        records.look(session)
        settle()
        XCTAssertEqual(said.words.count, 3)
    }

    func testTheGapBetweenTwoPromptsIsNotToldAsAnAnswer() throws {
        let first = stamp(Date())
        try asking(at: first)
        // The second look is given three seconds here, where it has a fifth of one, so that
        // the two writes below fall inside it however slow the machine.
        let records = records(confirm: 3)
        follow(records, [session])
        told(1)
        // Answered, and the next prompt open a few hundredths of a second later.
        let second = stamp(first.addingTimeInterval(5.04))
        try put("busy", at: first.addingTimeInterval(5))
        try asking(at: second)
        told(2)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertEqual(said.words, [.asking(first), .asking(second)], "one prompt, then the next: never 'gone' between")
    }

    // MARK: what is never told

    func testNothingIsToldOfASessionThatIsNotAsking() throws {
        try put("busy")
        let records = records()
        follow(records, [session])
        Thread.sleep(forTimeInterval: 0.2)
        try put("idle")
        try put("waiting", "input needed")
        try put("shell")
        try put("busy")
        settle()
        XCTAssertTrue(said.all.isEmpty, "told \(said.words)")
    }

    func testARecordLeftByAProcessThatHasGoneSaysNothing() throws {
        // The obvious trap: the program was killed with a prompt open, and its record still says so.
        try asking()
        world.end(41234)
        let records = records()
        follow(records, [session])
        settle()
        XCTAssertTrue(said.all.isEmpty, "told \(said.words)")
        XCTAssertEqual(records.cost.records, 0, "and it is not followed")
    }

    func testARecordThatCouldBeAnothersSaysNothing() throws {
        // Not named for the process it speaks of.
        try put("waiting", ClaudeSessionRecord.permissionPrompt, named: "copy.json")
        // Another session's.
        world.start(41235)
        try asking(pid: 41235, session: other)
        let records = records()
        follow(records, [session])
        settle()
        XCTAssertTrue(said.all.isEmpty, "told \(said.words)")

        // Two running processes that both say they are the session.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("copy.json"))
        world.start(41236)
        try asking()
        try asking(pid: 41236)
        settle()
        XCTAssertTrue(said.all.isEmpty, "told \(said.words)")
        XCTAssertEqual(records.cost.records, 0)
    }

    func testAFileThatCannotBeReadSaysNothingAndWithdrawsWhatItSaid() throws {
        try Data("{ not a record".utf8).write(to: folder.appendingPathComponent("41234.json"))
        let records = records()
        follow(records, [session])
        settle()
        XCTAssertTrue(said.all.isEmpty)
        XCTAssertEqual(records.cost.records, 0)

        // The record written afresh, as a session starting writes it, is found.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("41234.json"))
        let opened = stamp(Date())
        try asking(at: opened)
        told(1)
        // Then it is overwritten with something that is not a record at all.
        let handle = try FileHandle(forWritingTo: folder.appendingPathComponent("41234.json"))
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("{ half".utf8))
        try handle.close()
        told(2)
        XCTAssertEqual(said.words, [.asking(opened), .unknown])
    }

    func testAProcessGoingWithdrawsWhatItsRecordSaid() throws {
        let opened = stamp(Date())
        try asking(at: opened)
        let records = records()
        follow(records, [session])
        told(1)
        world.end(41234)
        told(2)
        XCTAssertEqual(said.words, [.asking(opened), .unknown])
        XCTAssertEqual(records.cost.records, 0)
        XCTAssertFalse(records.cost.timer, "nothing is left to read again")
    }

    func testAProcessThatWentUnnoticedIsFoundOutWhenTheRecordIsReadAgain() throws {
        try asking()
        let records = records(recheck: 0.3)
        follow(records, [session])
        told(1)
        XCTAssertTrue(records.cost.timer, "a record that says a prompt is open is read again now and then")
        world.end(41234, noticed: false)
        told(2)
        XCTAssertEqual(said.words.last, .unknown)
    }

    func testAFileTakenAwayOrGivenToAnotherSessionWithdrawsWhatItSaid() throws {
        try asking()
        let records = records()
        follow(records, [session])
        told(1)
        // A new conversation in the same program: the file now speaks of another session.
        try asking(session: other)
        told(2)
        XCTAssertEqual(said.words.last, .unknown)

        try asking()
        // Asked for again, as it is when the session is next heard from: the folder is looked
        // through afresh, whenever the look that followed the file's change happened to run.
        follow(records, [session])
        told(3, "it is this session's again")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("41234.json"))
        told(4)
        XCTAssertEqual(said.words.last, .unknown)
    }

    func testASessionNoLongerNamedIsNoLongerTold() throws {
        try asking()
        let records = records()
        follow(records, [session])
        told(1)
        follow(records, [other])
        Thread.sleep(forTimeInterval: 0.2)
        try put("busy")
        settle()
        XCTAssertEqual(said.words.count, 1, "nothing more of a session that was let go, not even that its record is no longer followed")
    }

    // MARK: what it costs

    func testCostCanBeReadFromInsideARecordCallback() throws {
        try asking()
        let reader = records()
        let measured = expectation(description: "read within callback")
        reader.follow([session]) { [weak reader] _, _ in
            XCTAssertEqual(reader?.cost.records, 1)
            measured.fulfill()
        }
        wait(for: [measured], timeout: 3)
    }

    func testNothingIsWatchedWhenNoSessionIsNamed() throws {
        try asking()
        let records = records()
        XCTAssertEqual(records.cost.records, 0)
        XCTAssertFalse(records.cost.folder)
        follow(records, [session])
        told(1)
        XCTAssertEqual(records.cost.records, 1)
        XCTAssertTrue(records.cost.folder)
        XCTAssertTrue(records.cost.timer)
        follow(records, [])
        Thread.sleep(forTimeInterval: 0.2)
        let cost = records.cost
        XCTAssertEqual(cost.records, 0)
        XCTAssertFalse(cost.folder)
        XCTAssertFalse(cost.timer)
    }

    func testTenSessionsAtRestCostOneLookEachAndNothingAfter() throws {
        var ids: Set<String> = []
        for index in 0..<10 {
            let pid = Int32(41300 + index)
            let id = "\(index)0000000-2222-4333-8444-555555555555"
            world.start(pid)
            try put(index % 2 == 0 ? "idle" : "busy", pid: pid, session: id)
            ids.insert(id)
        }
        let records = records()
        follow(records, ids)
        Thread.sleep(forTimeInterval: 2)
        let cost = records.cost
        XCTAssertEqual(cost.records, 10)
        XCTAssertEqual(cost.scans, 1, "the folder is looked through once")
        XCTAssertEqual(cost.looks, 10, "and each record read once more as its following begins")
        XCTAssertFalse(cost.timer, "with no prompt open nothing runs on a timer")
        XCTAssertTrue(said.all.isEmpty)
    }
}
