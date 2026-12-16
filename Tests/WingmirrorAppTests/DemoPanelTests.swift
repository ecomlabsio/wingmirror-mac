import WebKit
import WingmirrorBus
import XCTest
@testable import Wingmirror

@MainActor final class DemoPanelTests: XCTestCase {
    private let demo = PanelPage(port: 7399, demo: true)
    private let live = PanelPage(port: 7399, demo: false)

    func testDemoMenuReplacesLiveDetailsAndOnlyOffersDemoControlsAndQuit() {
        let delegate = AppDelegate(options: AppOptions(port: 7399, demo: true), bus: Bus())
        let menu = NSMenu()
        menu.addItem(withTitle: "Private store name", action: nil, keyEquivalent: "")
        delegate.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title),
                       ["Demo • Sample data only", "Show Demo Panel", "Shuffle Demo", "Exit Demo", "Quit Wingmirror"])
        XCTAssertTrue(menu.items.allSatisfy { !$0.hasSubmenu })
        for item in menu.items.dropFirst() where !item.isSeparatorItem {
            XCTAssertNotNil(item.action)
            XCTAssertTrue(item.target === delegate)
        }
    }

    func testDemoLoadsAnIsolatedPageWithoutAKeyOrHardwareControls() {
        let first = demo.configuration(token: "live-test-value", edge: true, snapshot: false, locked: true)
        let second = demo.configuration(token: "live-test-value", edge: true, snapshot: true, locked: false)
        for configuration in [first, second] {
            XCTAssertFalse(configuration.websiteDataStore.isPersistent)
            let scripts = configuration.userContentController.userScripts
            XCTAssertTrue(scripts.allSatisfy { $0.isForMainFrameOnly && $0.injectionTime == .atDocumentStart })
            let source = scripts.map(\.source).joined()
            XCTAssertTrue(source.contains("wingmirrorDemoMode = true"))
            XCTAssertTrue(source.contains("wingmirrorQuiet = true"))
            XCTAssertTrue(source.contains("wingmirrorEdge = false"))
            XCTAssertFalse(source.contains("wingmirrorToken"))
            XCTAssertFalse(source.contains("live-test-value"))
        }
        XCTAssertFalse(first.websiteDataStore === second.websiteDataStore)
        XCTAssertTrue(first.userContentController.userScripts.contains { $0.source.contains("wingmirrorLocked = true") })
    }

    func testLivePageStillGetsItsOwnKeyAndEdgeSetting() {
        XCTAssertFalse(AppOptions(port: 7399).demo)
        let page = live.configuration(token: "live-test-value", edge: true, snapshot: false, locked: false)
        let scripts = page.userContentController.userScripts
        XCTAssertTrue(scripts.allSatisfy { $0.isForMainFrameOnly })
        let source = scripts.map(\.source).joined()
        XCTAssertTrue(source.contains("wingmirrorToken = \"live-test-value\""))
        XCTAssertTrue(source.contains("wingmirrorEdge = true"))
        XCTAssertFalse(source.contains("wingmirrorDemoMode"))
        XCTAssertFalse(source.contains("wingmirrorQuiet"))
    }

    func testNavigationCannotSwitchModesOrLoadUserWidgetsInADemo() {
        XCTAssertEqual(demo.url.absoluteString, "http://127.0.0.1:7399/?demo=1")
        XCTAssertTrue(demo.allows(demo.url, mainFrame: true))
        XCTAssertTrue(live.allows(live.url, mainFrame: true))
        XCTAssertFalse(demo.allows(live.url, mainFrame: true))
        XCTAssertFalse(live.allows(demo.url, mainFrame: true))
        let agents = live.url.appendingPathComponent("widgets/agents/index.html")
        let custom = live.url.appendingPathComponent("widgets/my-private-widget/index.html")
        XCTAssertTrue(demo.allows(agents, mainFrame: false))
        XCTAssertFalse(demo.allows(agents, mainFrame: true))
        XCTAssertFalse(demo.allows(custom, mainFrame: false))
        XCTAssertTrue(live.allows(custom, mainFrame: false))
        XCTAssertFalse(demo.allows(live.url.appendingPathComponent("api/state"), mainFrame: false))
        XCTAssertFalse(demo.allows(URL(string: "http://127.0.0.1:7320/widgets/agents/index.html")!, mainFrame: false))
    }
}
