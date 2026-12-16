import XCTest
@testable import Wingmirror

/// Pure provider and action parsing. These tests never run a user command or ask GitHub.
final class ProviderTests: XCTestCase {
    func testStagedUnstagedAndDetachedGitStatus() {
        let status = GitReader.parseStatus("""
        # branch.head feature/shop
        # branch.ab +3 -12
        1 .M N... file
        2 R. N... name
        1 MM N... both
        u UU N... conflict
        ? a new file
        """)
        XCTAssertEqual(status.branch, "feature/shop")
        XCTAssertEqual([status.ahead, status.behind], [3, 12])
        XCTAssertEqual([status.staged, status.unstaged, status.untracked], [2, 3, 1])
        let detached = GitReader.parseStatus("# branch.oid abcde12345678\n# branch.head (detached)")
        XCTAssertTrue(detached.detached)
        XCTAssertEqual(detached.branch, "abcde12")
        XCTAssertNil(GitReader.parseLast("bad\tdate"))
        XCTAssertEqual(GitReader.parseLast("100\tA title\twith tabs\n")?.subject, "A title\twith tabs")
    }

    func testPullRequestChecksIncludeCommitAndWorkflowResults() {
        let reply = GitReader.parsePullRequest(#"{"number":3,"state":"OPEN","isDraft":true,"statusCheckRollup":[{"state":"SUCCESS"},{"status":"COMPLETED","conclusion":"FAILURE"},{"status":"IN_PROGRESS"}]}"#)
        XCTAssertEqual(reply?["checks"] as? [String: Int], ["passing": 1, "failing": 1, "pending": 1])
        XCTAssertEqual(reply?["draft"] as? Bool, true)
        XCTAssertNil(GitReader.parsePullRequest("{}"))
    }

    func testSystemPercentagesAreBoundedAndSizesUseBinaryUnits() {
        XCTAssertEqual([-0.1, 0, 0.541, 1.2].map(SystemSampler.percent), [0, 0, 54, 100])
        XCTAssertEqual(SystemSampler.gigabytes(1_610_612_736), 1.5)
    }

    func testActionFileRejectsAmbiguousInstructionsAndMisspelledConfirmation() throws {
        let action: [String: Any] = ["id": "desk", "label": "Desk", "open": "~/Desktop"]
        func parse(_ entries: [[String: Any]]) throws -> [OwnerActions.Action] {
            try OwnerActions.parse(JSONSerialization.data(withJSONObject: ["actions": entries]))
        }
        let valid = try XCTUnwrap(parse([action]).first)
        XCTAssertEqual(valid.label, "Desk")
        XCTAssertFalse(valid.confirm)
        XCTAssertThrowsError(try parse([action, action]))
        for extra in [["shortcut": "Desk"], ["confrm": true], ["confirm": 1], ["timeout": 0], ["open": "-x"]] as [[String: Any]] {
            XCTAssertThrowsError(try parse([action.merging(extra) { _, new in new }]))
        }
    }
}
