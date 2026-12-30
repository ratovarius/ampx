@testable import AmpX
import XCTest

extension XCTestCase {
    /// Tests share the app's container, so the default store would replace the user's saved file permissions.
    func isolatedBookmarkStore() throws -> SecurityScopedBookmarkStore {
        let suite = "BookmarkStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return SecurityScopedBookmarkStore(userDefaults: defaults)
    }
}
