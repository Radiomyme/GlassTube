import Foundation
import os

private let defaultsLog = Logger(subsystem: appSubsystem, category: "UserDefaults")

/// tvOS ends an app whose UserDefaults pass 1 MB. The system warns first; this logs the
/// warning so a device log shows why the app was stopped.
public enum UserDefaultsSizeWatch {
    /// How many of the largest keys `logFootprint()` names.
    static let largestKeyCount = 5

    /// Call once at launch.
    @MainActor public static func start() {
        Task {
            for await _ in NotificationCenter.default.notifications(named: UserDefaults.sizeLimitExceededNotification) {
                defaultsLog.fault("UserDefaults passed the system's size limit; the app may be stopped")
            }
        }
    }

    /// Logs the size of the app's UserDefaults and its 5 largest keys, once at launch, so a device
    /// log shows how close the stores come to Apple TV's limit. Runs off the main actor.
    public static func logFootprint() {
        Task.detached(priority: .utility) {
            // The app's own domain is what the limit counts; `dictionaryRepresentation()` adds the
            // global and registration domains, logged next to it for comparison.
            let defaults = UserDefaults.standard
            let own = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
            let sizes = footprint(of: own)
            let everything = encodedSize(defaults.dictionaryRepresentation())
            let largest = sizes.perKey.sorted { $0.value > $1.value }.prefix(largestKeyCount)
                .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            defaultsLog.notice(
                """
                UserDefaults footprint: app=\(sizes.total) bytes (all domains \(everything)), \
                largest: \(largest, privacy: .public)
                """)
        }
    }

    /// The binary property list size of `values` and of each of its values, in bytes.
    static func footprint(of values: [String: Any]) -> (total: Int, perKey: [String: Int]) {
        let total = encodedSize(values)
        var perKey: [String: Int] = [:]
        for (key, value) in values { perKey[key] = encodedSize(value) }
        return (total, perKey)
    }

    private static func encodedSize(_ value: Any) -> Int {
        do {
            return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).count
        } catch {
            return 0
        }
    }
}
