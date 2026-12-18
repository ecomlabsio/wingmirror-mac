import XCTest
@testable import Wingmirror

final class UpdateCheckTests: XCTestCase {
    private let root = "https://github.com/ecomlabsio/wingmirror-mac/releases/tag/"

    private func response(tag: String = "v1.0.0", page: String? = nil,
                          draft: Bool = false, prerelease: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "html_url": page ?? root + tag, "draft": draft, "prerelease": prerelease
        ])
    }

    func testPublicReleaseAndNotes() throws {
        XCTAssertEqual(UpdateCheck.latest.absoluteString, "https://api.github.com/repos/ecomlabsio/wingmirror-mac/releases/latest")
        XCTAssertEqual(UpdateCheck.notes.absoluteString, "https://wingmirror.app/#release")
        let release = try XCTUnwrap(UpdateCheck.release(from: response()))
        XCTAssertEqual(release.version, "1.0.0")
        XCTAssertEqual(release.page.absoluteString, root + "v1.0.0")
    }

    func testStableVersionsCompareNumerically() {
        XCTAssertTrue(UpdateCheck.isNewer("v1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0.1", than: "1.0"))
        XCTAssertTrue(UpdateCheck.isNewer("v1.0.2", than: "1.0.1"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.2", than: "1.0.2"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.2", than: "1.1.0"))
        XCTAssertTrue(UpdateCheck.isNewer("v1.1.0", than: "1.0.2"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.1.0", than: "1.1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.1.0", than: "1.1.1"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.0", than: "1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.9.9", than: "2.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.0", than: "unknown"))
    }

    func testOnlyPublishedStableReleasesAreOffered() throws {
        XCTAssertNil(UpdateCheck.release(from: try response(draft: true)))
        XCTAssertNil(UpdateCheck.release(from: try response(prerelease: true)))
        XCTAssertNil(UpdateCheck.release(from: Data("{}".utf8)))
        for tag in ["", "v", "v2.0.0-rc.1", "2beta", "2..0", "v2.0.", "v2.0.0.1", "vv2",
                    "02.0.0", "2.-1.0", "2/extra", "999999999999999999999999"] {
            XCTAssertNil(UpdateCheck.release(from: try response(tag: tag)), tag)
            XCTAssertFalse(UpdateCheck.isNewer(tag, than: "1.0.0"), tag)
        }
    }

    func testPageMustMatchExactPublicRepositoryAndTag() throws {
        let page = root + "v1.0.0"
        for link in [root + "v1.0.1", page + "?ref=test", page + "#section",
                     page.replacingOccurrences(of: "wingmirror-mac", with: "wingmirror"),
                     page.replacingOccurrences(of: "ecomlabsio", with: "other"),
                     page.replacingOccurrences(of: "https:", with: "http:"),
                     page.replacingOccurrences(of: "github.com", with: "github.com.example.org"),
                     page.replacingOccurrences(of: "github.com", with: "name@github.com")] {
            XCTAssertNil(UpdateCheck.release(from: try response(page: link)), link)
        }
    }
}
