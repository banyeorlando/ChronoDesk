import Foundation

public enum RuntimePolicy {
    public static func allowsMultipleInstances(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["CHRONODESK_ALLOW_MULTIPLE_INSTANCES"] == "1"
    }

    public static func opensHistoryAtLaunch(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["CHRONODESK_OPEN_HISTORY"] == "1"
    }

    public static func historySnapshotPath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        guard let path = environment["CHRONODESK_HISTORY_SNAPSHOT_PATH"], !path.isEmpty else {
            return nil
        }
        return path
    }
}
