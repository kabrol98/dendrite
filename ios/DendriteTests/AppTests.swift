import Foundation
import Testing
@testable import Dendrite

@MainActor struct AppTests {
    private let chat = ChatPrompt(instructions: "Be brief.", turns: [.init(isStudent: true, text: "What does a ribosome do?")], jpeg: nil)

    @Test func theAppUsesTheRealProviderUnlessLaunchedAsADemo() {
        #expect(AppModel.standard().mode == .live)
    }
}
