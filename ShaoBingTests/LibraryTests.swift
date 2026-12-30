import XCTest
@testable import ShaoBing

final class LibraryTests: XCTestCase {
    func testPrivateBrowsingSkipsWrites() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "incognitoMode")
        let library = Library(defaults: defaults)
        library.recordSearch("private")
        library.visit(Post(id: 8, title: "local", author: "sample", forum: "test"))
        XCTAssertTrue(library.searchHistory.isEmpty)
        XCTAssertTrue(library.recent.isEmpty)
        XCTAssertFalse(library.isRead(8))
    }

    func testAccountIsolation() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let library = Library(defaults: defaults, userID: 101)
        library.recordSearch("alpha")
        library.visit(Post(id: 1, title: "A", author: "u1", forum: "f"))
        library.toggle(Post(id: 1, title: "A", author: "u1", forum: "f"))

        library.selectAccount(202)
        XCTAssertTrue(library.searchHistory.isEmpty)
        XCTAssertTrue(library.recent.isEmpty)
        XCTAssertFalse(library.isRead(1))
        XCTAssertFalse(library.contains(Post(id: 1, title: "A", author: "u1", forum: "f")))

        library.recordSearch("beta")
        library.selectAccount(101)
        XCTAssertEqual(library.searchHistory, ["alpha"])
        XCTAssertTrue(library.isRead(1))
        XCTAssertTrue(library.contains(Post(id: 1, title: "A", author: "u1", forum: "f")))

        library.selectAccount(nil)
        XCTAssertTrue(library.searchHistory.isEmpty)
        XCTAssertFalse(library.isRead(1))
    }
}
