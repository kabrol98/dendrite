import SwiftUI

@main
struct LoopbackSpikeApp: App {
    @State private var model = TestModel()

    var body: some Scene {
        WindowGroup { ContentView(model: model) }
    }
}
