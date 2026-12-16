import AppKit
import XCTest
@testable import WingmirrorInstall

final class InstallerScriptTests: XCTestCase {
    private var folder: URL!
    private var staged: URL { folder.appendingPathComponent("Stage/Wingmirror.app", isDirectory: true) }
    private var installed: URL { folder.appendingPathComponent("My Apps/Wingmirror.app", isDirectory: true) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try makeApp(staged, "new")
        try FileManager.default.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeApp(_ folder: URL, _ marker: String, id: String = BundleInstaller.identifier) throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(["CFBundleIdentifier": id]).write(to: folder.appendingPathComponent("Contents/Info.plist"))
        try Data(marker.utf8).write(to: folder.appendingPathComponent("marker"))
    }

    private func marker(_ folder: URL) throws -> String {
        try String(contentsOf: folder.appendingPathComponent("marker"), encoding: .utf8)
    }

    func testRestartSelectsOnlyTheRegisteredMenuAppFromThisBundle() {
        let id = BundleInstaller.identifier
        XCTAssertTrue(BundleInstaller.isMenuApp(at: installed, bundle: installed, id: id, policy: .accessory))
        XCTAssertFalse(BundleInstaller.isMenuApp(at: installed, bundle: installed, id: id, policy: .prohibited))
        XCTAssertFalse(BundleInstaller.isMenuApp(at: installed, bundle: nil, id: nil, policy: .prohibited))
        XCTAssertFalse(BundleInstaller.isMenuApp(at: installed, bundle: staged, id: id, policy: .accessory))
        XCTAssertFalse(BundleInstaller.isMenuApp(at: installed, bundle: installed, id: "other", policy: .accessory))
    }

    func testFirstInstallAndReplacementKeepOldBuildUntilVerification() throws {
        try BundleInstaller.install(staged, at: installed, verify: { _ in })
        XCTAssertEqual(try marker(installed), "new")
        try makeApp(staged, "newer")
        var checks: [URL] = []
        try BundleInstaller.install(staged, at: installed, verify: { app in
            checks.append(app)
            XCTAssertEqual(try self.marker(app), "newer")
            if app == self.installed { XCTAssertEqual(try self.marker(self.staged), "new") }
        })
        XCTAssertEqual(checks, [staged, installed])
    }

    func testFailedCheckRollsBackTheInstall() throws {
        try makeApp(installed, "old")
        XCTAssertThrowsError(try BundleInstaller.install(staged, at: installed, verify: { app in
            if app == self.installed { throw BundleInstaller.Failure("Test failure after exchange") }
        }))
        XCTAssertEqual(try marker(installed), "old")
        XCTAssertEqual(try marker(staged), "new")
    }

    func testRejectedBuildLeavesOldAppRunningAndInPlace() throws {
        try makeApp(installed, "old")
        XCTAssertThrowsError(try BundleInstaller.install(staged, at: installed, verify: { _ in
            throw BundleInstaller.Failure("Test failure before exchange")
        }, beforeExchange: { XCTFail("Must verify the candidate before attempting to quit") }))
        XCTAssertEqual(try marker(installed), "old")
    }

    func testAnotherAppOrALinkAtTheDestinationIsPreserved() throws {
        try makeApp(installed, "someone else", id: "another.app")
        XCTAssertThrowsError(try BundleInstaller.install(staged, at: installed, verify: { _ in }))
        XCTAssertEqual(try marker(installed), "someone else")
        let link = folder.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: staged)
        XCTAssertThrowsError(try BundleInstaller.install(staged, at: link, verify: { _ in }))
        XCTAssertEqual(try marker(link), "new")
    }
}
