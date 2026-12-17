import Foundation
import UIKit

/// Generic key/value metadata payload sent with a bug report.
///
/// Keys double as display labels rendered verbatim by the backend (GitHub
/// markdown body, Jira ADF). Units are baked into the key where ambiguity is
/// possible (`Screen Width (points)` vs `Screen Width (pixels)`).
typealias BugReportMetadata = [String: Any]

/// Wire keys for the metadata payload. Keys are human-readable display labels.
enum MetadataKeys {
    static let device = "Device"
    static let manufacturer = "Manufacturer"
    static let model = "Model"
    static let osVersion = "OS Version"
    static let appVersion = "App Version"
    static let appBuildNumber = "App Build Number"
    static let bugScreenSDK = "BugScreen SDK"
    static let bundleIdentifier = "Bundle Identifier"
    static let screenWidthPoints = "Screen Width (points)"
    static let screenHeightPoints = "Screen Height (points)"
    static let screenWidthPixels = "Screen Width (pixels)"
    static let screenHeightPixels = "Screen Height (pixels)"
    static let screenScale = "Screen Scale"
    static let totalMemory = "Total Memory"
    static let availableMemory = "Available Memory"
    static let locale = "Locale"
    static let appearance = "Appearance"
}

enum MetadataCollector {
    static func collect(customData: [String: String]? = nil) -> BugReportMetadata {
        let bounds = UIScreen.main.bounds
        let nativeBounds = UIScreen.main.nativeBounds
        let model = deviceModel()
        var metadata: BugReportMetadata = [
            MetadataKeys.device: "Apple \(model)",
            MetadataKeys.manufacturer: "Apple",
            MetadataKeys.model: model,
            MetadataKeys.osVersion: UIDevice.current.systemVersion,
            MetadataKeys.appVersion: appVersion(),
            MetadataKeys.appBuildNumber: buildNumber(),
            MetadataKeys.bugScreenSDK: BugScreenSDK.version,
            MetadataKeys.bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
            MetadataKeys.screenWidthPoints: Int(bounds.width),
            MetadataKeys.screenHeightPoints: Int(bounds.height),
            MetadataKeys.screenWidthPixels: Int(nativeBounds.width),
            MetadataKeys.screenHeightPixels: Int(nativeBounds.height),
            MetadataKeys.screenScale: "\(UIScreen.main.scale)x",
            MetadataKeys.totalMemory: formatBytes(ProcessInfo.processInfo.physicalMemory),
            MetadataKeys.availableMemory: formatBytes(availableMemory()),
            MetadataKeys.locale: Locale.current.identifier,
            MetadataKeys.appearance: appearanceName(effectiveUserInterfaceStyle()),
        ]
        if let customData {
            for (key, value) in customData {
                metadata[key] = value
            }
        }
        return metadata
    }

    // MARK: - Appearance

    static func appearanceName(_ style: UIUserInterfaceStyle) -> String {
        switch style {
        case .dark: "Dark"
        case .light: "Light"
        default: "Unknown" // .unspecified + any future case
        }
    }

    /// The interface style the app is actually rendering. Reads the key window's
    /// trait collection so it honours an app-level `overrideUserInterfaceStyle`
    /// and matches what the tester saw in the screenshot — rather than the raw
    /// system setting from `UIScreen.main`, which an override app can differ from.
    /// This mirrors Android, which reads the (overridable) Activity configuration.
    /// Falls back to the screen's system style when no key window is available.
    private static func effectiveUserInterfaceStyle() -> UIUserInterfaceStyle {
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        return keyWindow?.traitCollection.userInterfaceStyle
            ?? UIScreen.main.traitCollection.userInterfaceStyle
    }

    // MARK: - Device Information

    private static func deviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)

        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else {
                return identifier
            }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
    }

    // MARK: - App Information

    private static func appVersion() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }

    private static func buildNumber() -> String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
    }

    // MARK: - System Information

    private static func availableMemory() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4

        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(MACH_TASK_BASIC_INFO),
                    $0,
                    &count
                )
            }
        }

        if result == KERN_SUCCESS {
            let totalMemory = ProcessInfo.processInfo.physicalMemory
            let usedMemory = UInt64(info.resident_size)
            return totalMemory > usedMemory ? totalMemory - usedMemory : 0
        }

        return 0
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.2f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.2f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}
