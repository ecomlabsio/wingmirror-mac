import XCTest
import WingmirrorPanel
@testable import Wingmirror

final class GrantNamesTests: XCTestCase {
    /// Widget Permissions asks in plain words, so every action that needs a grant has some.
    func testEveryGuardedActionHasWordsForTheMenu() {
        for action in WidgetKit.guardedActions {
            let words = AppDelegate.actionNames[action]
            XCTAssertNotNil(words, "\(action) would be shown by its raw name")
            XCTAssertFalse(words?.contains("_") ?? true)
        }
    }
}
