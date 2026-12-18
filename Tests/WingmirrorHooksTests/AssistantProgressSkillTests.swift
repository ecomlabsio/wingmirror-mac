import XCTest
@testable import WingmirrorHooks

final class AssistantProgressSkillTests: XCTestCase {
    private func fixture() throws -> AssistantProgressSkill {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return AssistantProgressSkill(home: folder)
    }

    func testInstallAndRemoveOnlyTheExactSkill() throws {
        let skill = try fixture()
        XCTAssertEqual(skill.state(), .available)
        try skill.install()
        XCTAssertEqual(skill.state(), .installed)
        XCTAssertThrowsError(try skill.install())
        let other = skill.destination.deletingLastPathComponent().appendingPathComponent("other")
        try Data("keep".utf8).write(to: other)
        try skill.remove { path in
            XCTAssertEqual(path, skill.destination)
            try FileManager.default.removeItem(at: path)
        }
        XCTAssertEqual(skill.state(), .available)
        XCTAssertEqual(try Data(contentsOf: other), Data("keep".utf8))
    }

    func testChangedFilesAndUnexpectedContentsAreProtected() throws {
        for name in ["SKILL.md", "scripts/progress.sh", "scripts/other", "notes"] {
            let skill = try fixture()
            try skill.install()
            let file = skill.destination.appendingPathComponent(name)
            try Data("mine".utf8).write(to: file)
            XCTAssertEqual(skill.state(), .conflict)
            XCTAssertThrowsError(try skill.install())
            XCTAssertThrowsError(try skill.remove { _ in XCTFail("would discard user files") })
            XCTAssertEqual(try Data(contentsOf: file), Data("mine".utf8))
        }
    }

    func testSymbolicLinksCannotRedirectInstallationOrRemoval() throws {
        for name in ["", "scripts", "scripts/progress.sh", "SKILL.md"] {
            let skill = try fixture()
            try skill.install()
            let file = name.isEmpty ? skill.destination : skill.destination.appendingPathComponent(name)
            let other = skill.destination.deletingLastPathComponent().appendingPathComponent("other")
            try FileManager.default.moveItem(at: file, to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            XCTAssertEqual(skill.state(), .conflict)
            XCTAssertThrowsError(try skill.install())
            XCTAssertThrowsError(try skill.remove { _ in XCTFail("would remove a link") })
        }
        let skill = try fixture()
        let parent = skill.destination.deletingLastPathComponent()
        let agents = parent.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: agents)
        XCTAssertEqual(skill.state(), .conflict)
        XCTAssertThrowsError(try skill.install())
    }
}
