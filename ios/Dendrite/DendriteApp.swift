import SwiftUI

@main
struct DendriteApp: App {
    @State private var account = AppModel.standard()
    @State private var study = DendriteApp.open()

    private static func open() -> Result<StudyModel, any Error> {
        do {
            #if DEBUG
            if let scenario = DemoSeed.scenario() {
                return .success(try DemoSeed.openStandard(scenario))
            }
            #endif
            return .success(try .standard())
        } catch { return .failure(error) }
    }

    var body: some Scene {
        WindowGroup {
            switch study {
            case .success(let study):
                // Erasing or restoring everything starts the screens again with nothing held over.
                RootView(study: study, account: account).id(study.generation)
            case .failure:
                ContentUnavailableView {
                    Label("Your study data could not be opened", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Nothing was deleted. If the iPad’s storage is almost full, free some space and try again. Otherwise check for an update. Don’t delete the app: that would erase everything since your last backup.\nVersion \(AppInfo.version)")
                } actions: {
                    Button("Try again") { study = Self.open() }
                }
            }
        }
        .commands { KeyMenu() }
    }
}
