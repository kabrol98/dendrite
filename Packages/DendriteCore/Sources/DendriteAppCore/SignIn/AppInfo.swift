import Foundation

public enum AppInfo {
    public static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "unknown") (\(info?["CFBundleVersion"] ?? "unknown"))"
    }
}
