import XCTest
@testable import Wingmirror
import WingmirrorBus

final class SetupAgentNameTests: XCTestCase {
    /// The bus leaves the setup window's test out of the day's figures by the name it is asked
    /// under, so the two have to be the one name.
    func testTheTestIsAskedUnderTheNameTheBusLeavesOut() {
        XCTAssertEqual(SetupTrial.agent, Bus.setupAgent)
    }
}
