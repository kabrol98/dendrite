import Foundation
import Testing
@testable import Dendrite

@MainActor struct BundleTests {
    @Test func shippedCardBundleExcludesNotes() {
        #expect(Bundle.main.url(forResource: "review", withExtension: "md") == nil)
        #expect(Bundle.main.url(forResource: "README", withExtension: "md") == nil)
    }
}
