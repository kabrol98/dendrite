import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// A double tap must not also press what took the button's place.
@MainActor struct TapGuardTests {
    @Observable final class Page { var question = "first" }
    private struct Host: View {
        let page: Page
        var body: some View { Target().ignoresTapsAtFirst(page.question) }
    }
    /// SwiftUI hands a touch to a UIKit view inside it only where it takes taps.
    private struct Target: UIViewRepresentable {
        func makeUIView(context: Context) -> UIButton { UIButton() }
        func updateUIView(_: UIButton, context: Context) {}
    }

    @Test func tapsCountOnlyAfterAMomentAndAgainAfterAChange() async throws {
        let page = Page(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        let controller = UIHostingController(rootView: Host(page: page))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        func takesTaps() -> Bool {
            controller.view.layoutIfNeeded()
            return controller.view.hitTest(CGPoint(x: controller.view.bounds.midX, y: controller.view.bounds.midY), with: nil) is UIButton
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!takesTaps())
        try await Task.sleep(for: .milliseconds(800))
        #expect(takesTaps())
        page.question = "second"
        try await Task.sleep(for: .milliseconds(200))
        #expect(!takesTaps())
        try await Task.sleep(for: .milliseconds(800))
        #expect(takesTaps())
    }
}
