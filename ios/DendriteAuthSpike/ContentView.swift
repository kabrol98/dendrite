import SwiftUI
import UIKit

struct ContentView: View {
    @State var model: AppModel
    @State private var confirmForget = false
    @Environment(\.scenePhase) private var scenePhase
    private let diagram = Diagram.png()

    private var isLive: Bool { model.mode == .live }
    private var idle: Bool { model.activity == nil }
    private var canSend: Bool { idle && model.connection == .signedIn(plan: true) && model.selectedModel != nil }

    var body: some View {
        NavigationStack {
            Form {
                modeSection
                connectionSection
                outputSection
                requestSection
                logSection
            }
            .navigationTitle("Dendrite sign-in test")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(isLive ? .red : .blue)
        .task { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.returnedToForeground() } }
        }
    }

    private var modeSection: some View {
        Section {
            Picker("Mode", selection: Binding(get: { model.mode }, set: { mode in Task { await model.select(mode) } })) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!idle)
            Label(isLive ? "LIVE: buttons send requests to OpenAI and use your ChatGPT plan" : "MOCK: fake provider, nothing leaves this iPad",
                  systemImage: isLive ? "exclamationmark.triangle.fill" : "testtube.2")
                .font(.headline)
                .foregroundStyle(.white)
                .listRowBackground(isLive ? Color.red : Color.blue)
                .accessibilityIdentifier("mode-banner")
            if !isLive {
                Picker("Mock behavior", selection: $model.scenario) {
                    ForEach(MockScenario.allCases) { Text($0.rawValue).tag($0) }
                }
                .disabled(!idle)
            }
        }
    }

    private var connectionSection: some View {
        Section("Connection") {
            LabeledContent("Status", value: status).accessibilityIdentifier("status")
            if let activity = model.activity {
                HStack {
                    ProgressView()
                    Text(activity.rawValue)
                    Spacer()
                    if activity != .disconnect { Button("Cancel", role: .cancel) { model.cancel() } }
                }
            }
            if !model.notice.isEmpty { Text(model.notice).accessibilityIdentifier("notice") }
            Button(signInLabel) { model.signIn() }.disabled(!idle)
            switch model.connection {
            case .signedIn, .unreadable:
                Button("Disconnect", role: .destructive) { model.disconnect() }.disabled(!idle)
            case .signedOut(registered: true):
                Button("Forget saved registration", role: .destructive) { confirmForget = true }
                    .disabled(!idle)
                    .confirmationDialog("Register again next time?", isPresented: $confirmForget, titleVisibility: .visible) {
                        Button("Forget registration", role: .destructive) { model.forgetRegistration() }
                    } message: {
                        Text("Use this only if sign-in keeps failing with the saved registration. The next sign-in will create another one.")
                    }
            case .signedOut: EmptyView()
            }
            if isLive { Link("Manage usage in ChatGPT settings", destination: URL(string: "https://chatgpt.com/settings/usage")!) }
        }
    }

    private var status: String {
        switch model.connection {
        case .signedOut(registered: false): "Not signed in"
        case .signedOut(registered: true): "Not signed in (registration saved)"
        case .signedIn(plan: true): isLive ? "Signed in, using ChatGPT plan" : "Signed in, plan access (mock)"
        case .signedIn(plan: false): "Signed in, NO plan access"
        case .unreadable: "Saved access could not be read"
        }
    }

    private var signInLabel: String {
        switch model.connection {
        case .signedIn(plan: false): "Ask for plan access again"
        case .signedIn(plan: true): "Sign in again"
        default: "Continue with ChatGPT" + (isLive ? "" : " (mock)")
        }
    }

    private var requestSection: some View {
        Section("Requests") {
            Button("List models") { model.loadModels() }
                .disabled(!idle || model.connection != .signedIn(plan: true))
            if !model.models.isEmpty {
                Picker("Model", selection: $model.selectedModel) {
                    ForEach(model.models) { Text($0.name).tag(Optional($0.slug)) }
                }
                .disabled(!idle)
            }
            request("Send text prompt (1 request)", Prompt.explanation) { model.send(.text) }
            request("Optional: test image input (sends 1 more request)", Prompt.imageQuestion) { model.send(.image(png: diagram)) }
            if let image = UIImage(data: diagram) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 220)
                    .accessibilityLabel("Synthetic diagram that the image test sends")
            }
            request("Optional: test structured output (sends 1 more request)", Prompt.question) { model.send(.structured) }
        }
    }

    private func request(_ title: String, _ prompt: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(title, action: action).disabled(!canSend)
            Text(prompt).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var outputSection: some View {
        if !model.output.isEmpty {
            Section("Response") {
                if let question = model.question {
                    Text(verbatim: question.question).font(.headline)
                    Text(verbatim: "A. " + question.option_a)
                    Text(verbatim: "B. " + question.option_b)
                    Text(verbatim: "Correct: " + question.correct_option.uppercased()).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: model.output).textSelection(.enabled).accessibilityIdentifier("output")
                }
            }
        }
    }

    private var logSection: some View {
        Section {
            Button("Copy log") { UIPasteboard.general.string = model.logForCopying }
            Button("Clear log", role: .destructive) { model.clearLog() }
            Text(verbatim: model.logText.isEmpty ? "No entries" : model.logText)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .accessibilityIdentifier("log")
        } header: { Text("Diagnostic log") } footer: { Text("Update marker, first launched: \(model.marker)") }
    }
}

/// A synthetic labeled drawing for the image test.
enum Diagram {
    @MainActor static func png() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 640, height: 320), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
            UIColor.systemTeal.setFill()
            UIBezierPath(ovalIn: CGRect(x: 230, y: 70, width: 180, height: 110)).fill()
            UIBezierPath(ovalIn: CGRect(x: 255, y: 170, width: 130, height: 60)).fill()
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 40, y: 165, width: 560, height: 12))
            UIColor.systemPurple.setFill()
            for index in 0..<5 { context.cgContext.fillEllipse(in: CGRect(x: 400 + index * 34, y: 60 - index * 6, width: 28, height: 28)) }
            func label(_ text: String, _ x: CGFloat, _ y: CGFloat) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24), .foregroundColor: UIColor.black])
            }
            label("Ribosome", 260, 105)
            label("mRNA", 50, 185)
            label("Growing protein", 420, 95)
        }
    }
}
