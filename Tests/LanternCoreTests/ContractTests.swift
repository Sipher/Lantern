import XCTest
@testable import LanternCore
final class ContractTests: XCTestCase { func testNotReadyByDefault() { XCTAssertFalse(BackendSnapshot().isReady) } }
