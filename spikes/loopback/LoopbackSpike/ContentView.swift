import SwiftUI
import UIKit

struct ContentView: View {
    @Bindable var model: TestModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Tests") {
                    ForEach(TestCase.allCases) { test in
                        Button(test.title) { model.start(test) }
                            .disabled(model.isRunning)
                    }
                    Picker("Simulated fault (checks the log only)", selection: $model.fault) {
                        ForEach(Fault.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .disabled(model.isRunning)
                }
                Section("Result") {
                    Text(model.verdict).font(.headline).textSelection(.enabled)
                }
                Section("Log") {
                    HStack {
                        Button(copied ? "Copied" : "Copy log") {
                            UIPasteboard.general.string = model.logText
                            copied = true
                        }
                        Spacer()
                        Button("Clear log", role: .destructive) { model.clearLog() }
                            .disabled(model.isRunning)
                    }
                    .buttonStyle(.borderless)
                    Text(model.logText.isEmpty ? "Empty" : model.logText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Loopback spike")
        }
        .onChange(of: model.logText) { copied = false }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(to: phase) }
    }
}
