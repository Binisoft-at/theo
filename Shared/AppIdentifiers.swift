import Foundation

/// Identifiers from Config/Base.xcconfig, exposed to code through Info.plist. Shared by the app
/// targets (and future watch app / extensions), so nothing is hard-coded in Swift.
enum AppIdentifiers {
    /// The app's own container (Theo's data).
    static var appCloudKitContainer: String? { value(for: "AppCloudKitContainer") }
    /// Cross-app container for small events and summaries only, never an app's schema.
    static var sharedCloudKitContainer: String? { value(for: "SharedCloudKitContainer") }
    static var sharedAppGroup: String? { value(for: "SharedAppGroup") }

    /// Handoff: the task whose details are open ("<app bundle ID>.task", listed under
    /// `NSUserActivityTypes` in Info.plist). The same on iPhone, iPad and Mac, whatever the
    /// bundle running it, so the other device recognises it.
    static var taskActivity: String { activityPrefix + ".task" }
    /// Handoff: the page in front ("<app bundle ID>.page").
    static var pageActivity: String { activityPrefix + ".page" }

    /// The app's bundle ID from Info.plist (`TheoActivityPrefix`).
    private static var activityPrefix: String {
        value(for: "TheoActivityPrefix") ?? Bundle.main.bundleIdentifier ?? "at.binisoft.theo"
    }

    private static func value(for key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }
}
