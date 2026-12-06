import Foundation

public enum DatabaseLocation {
    public static func resolve(
        applicationSupport: URL? = nil,
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let explicit = environment["CHRONODESK_DATABASE_PATH"], !explicit.isEmpty {
            return URL(fileURLWithPath: explicit)
        }
        let root = applicationSupport ?? fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        let candidates = [
            root.appendingPathComponent("chronodesk/chronodesk.db"),
            root.appendingPathComponent("ChronoDesk/chronodesk.db"),
            root.appendingPathComponent("Electron/chronodesk.db"),
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
            ?? candidates[1]
    }
}
