import XCTest
@testable import LanternCore

final class ResourceTests: XCTestCase {
    var temp: URL!
    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appending(path: "lantern-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp.appending(path: "Resources"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    /// The manifest names what gets downloaded and installed, so the folder Lantern is started in has no say.
    func testTheWorkingDirectoryIsNotASource() throws {
        try Data("{}".utf8).write(to: temp.appending(path: "Resources/\(ResourceLocator.manifestName)"))
        let fm = FileManager.default, before = fm.currentDirectoryPath
        XCTAssertTrue(fm.changeCurrentDirectoryPath(temp.path))
        defer { _ = fm.changeCurrentDirectoryPath(before) }
        let found = ResourceLocator.locate(explicit: nil)
        XCTAssertTrue(ResourceLocator.isValid(found), "the repo's own folder is still found")
        XCTAssertFalse(found.resolvingSymlinksInPath().path.hasPrefix(temp.resolvingSymlinksInPath().path))
        XCTAssertEqual(ResourceLocator.locate(explicit: nil, bundle: nil, searchUpFrom: [temp.appending(path: "a/b")]).path, temp.appending(path: "Resources").path)
    }

    func testRecipesAreReadOnce() throws {
        let folder = temp.appending(path: "Resources"), file = folder.appending(path: "steam.json")
        try FileManager.default.copyItem(at: ResourceLocator.locate(explicit: nil).appending(path: "steam.json"), to: file)
        XCTAssertEqual(ResourceLocator.recipe("steam", in: folder)?.id, "steam")
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(ResourceLocator.recipe("steam", in: folder)?.id, "steam")
        XCTAssertNil(ResourceLocator.recipe("steam", in: temp), "each folder has its own")
        XCTAssertNil(ResourceLocator.recipe("../steam", in: folder))
        // A broken file is not remembered as missing.
        let other = folder.appending(path: "other.json")
        try Data("{".utf8).write(to: other)
        XCTAssertNil(ResourceLocator.recipe("other", in: folder))
        try FileManager.default.copyItem(at: ResourceLocator.locate(explicit: nil).appending(path: "steam.json"), to: temp.appending(path: "s.json"))
        try Data(contentsOf: temp.appending(path: "s.json")).write(to: other)
        XCTAssertNotNil(ResourceLocator.recipe("other", in: folder))
    }
}
