import Flutter
import Foundation
import Security
import UIKit
import WidgetKit

private enum CampusWidgetNativeContract {
    static let channel = "edu.zjxu.jxucampushub/widget"
    static let appGroup = "group.edu.zjxu.jxucampushub"
    static let keychainService = "edu.zjxu.jxucampushub.widget"
    static let keychainSharedSuffix = "edu.zjxu.jxucampushub.shared"
    static let snapshotKey = "campus_widget_snapshot_v2"
    static let widgetKind = "edu.zjxu.jxucampushub.campus_widget"
}

private enum CampusWidgetSharedStore {
    private static func provisioningEntitlements() -> [String: Any]? {
        guard
            let url = Bundle.main.url(
                forResource: "embedded",
                withExtension: "mobileprovision"
            ),
            let data = try? Data(contentsOf: url),
            let raw = String(data: data, encoding: .isoLatin1),
            let start = raw.range(of: "<plist"),
            let end = raw.range(of: "</plist>")
        else {
            return nil
        }

        let plistText = String(raw[start.lowerBound..<end.upperBound])
        guard
            let plistData = plistText.data(using: .utf8),
            let plist = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
            ) as? [String: Any]
        else {
            return nil
        }

        return plist["Entitlements"] as? [String: Any]
    }

    private static func resolvedAppGroups() -> [String] {
        var candidates = [String]()
        var seen = Set<String>()

        func append(_ group: String) {
            let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                return
            }
            candidates.append(trimmed)
        }

        if let altGroups = Bundle.main.object(
            forInfoDictionaryKey: "ALTAppGroups"
        ) as? [String] {
            altGroups.forEach(append)
        }

        if let entitlements = provisioningEntitlements(),
           let groups = entitlements["com.apple.security.application-groups"]
               as? [String] {
            groups.forEach(append)
        }

        append(CampusWidgetNativeContract.appGroup)

        return candidates.filter {
            FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: $0
            ) != nil
        }
    }

    private static func resolvedKeychainAccessGroup() -> String? {
        guard let entitlements = provisioningEntitlements() else {
            return nil
        }

        if let teamId = entitlements["com.apple.developer.team-identifier"]
            as? String,
           !teamId.isEmpty {
            return "\(teamId).\(CampusWidgetNativeContract.keychainSharedSuffix)"
        }

        if let appId = entitlements["application-identifier"] as? String,
           let dotIndex = appId.firstIndex(of: ".") {
            let prefix = String(appId[..<dotIndex])
            if !prefix.isEmpty {
                return "\(prefix).\(CampusWidgetNativeContract.keychainSharedSuffix)"
            }
        }

        return nil
    }

    static func write(_ rawJSON: String) -> Bool {
        var wroteAny = false

        for group in resolvedAppGroups() {
            if let defaults = UserDefaults(suiteName: group) {
                defaults.set(
                    rawJSON,
                    forKey: CampusWidgetNativeContract.snapshotKey
                )
                wroteAny = true
            }
        }

        if let data = rawJSON.data(using: .utf8) {
            if writeKeychain(
                data,
                accessGroup: resolvedKeychainAccessGroup()
            ) {
                wroteAny = true
            }
        }

        return wroteAny
    }

    static func read() -> String? {
        for group in resolvedAppGroups() {
            if let defaults = UserDefaults(suiteName: group),
               let value = defaults.string(
                   forKey: CampusWidgetNativeContract.snapshotKey
               ),
               !value.isEmpty {
                return value
            }
        }

        if let value = readKeychain(
            accessGroup: resolvedKeychainAccessGroup()
        ),
           !value.isEmpty {
            return value
        }

        return readKeychain(accessGroup: nil)
    }

    private static func writeKeychain(
        _ data: Data,
        accessGroup: String?
    ) -> Bool {
        var baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: CampusWidgetNativeContract.keychainService,
            kSecAttrAccount as String: CampusWidgetNativeContract.snapshotKey,
        ]

        if let accessGroup {
            baseQuery[kSecAttrAccessGroup as String] = accessGroup
        }

        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    private static func readKeychain(accessGroup: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: CampusWidgetNativeContract.keychainService,
            kSecAttrAccount as String: CampusWidgetNativeContract.snapshotKey,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }
}

private enum CampusWidgetStorageDiagnostics {
    struct Report {
        let appGroupsFound: Int
        let keychainStatus: OSStatus
        let teamIdPresent: Bool
    }

    static func current() -> Report {
        let entitlements = provisioningEntitlements()
        let candidates = appGroupCandidates(
            entitlements: entitlements
        )

        let appGroupsFound = candidates.filter {
            FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: $0
            ) != nil
        }.count

        let teamIdPresent = {
            guard
                let teamId = entitlements?[
                    "com.apple.developer.team-identifier"
                ] as? String
            else {
                return false
            }

            return !teamId.isEmpty
        }()

        let keychainStatus = readKeychainStatus(
            accessGroup: resolvedKeychainAccessGroup(
                entitlements: entitlements
            )
        )

        return Report(
            appGroupsFound: appGroupsFound,
            keychainStatus: keychainStatus,
            teamIdPresent: teamIdPresent
        )
    }

    private static func provisioningEntitlements() -> [String: Any]? {
        guard
            let url = Bundle.main.url(
                forResource: "embedded",
                withExtension: "mobileprovision"
            ),
            let data = try? Data(contentsOf: url),
            let raw = String(data: data, encoding: .isoLatin1),
            let start = raw.range(of: "<plist"),
            let end = raw.range(of: "</plist>")
        else {
            return nil
        }

        let plistText = String(raw[start.lowerBound..<end.upperBound])
        guard
            let plistData = plistText.data(using: .utf8),
            let plist = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
            ) as? [String: Any]
        else {
            return nil
        }

        return plist["Entitlements"] as? [String: Any]
    }

    private static func appGroupCandidates(
        entitlements: [String: Any]?
    ) -> [String] {
        var candidates = [String]()
        var seen = Set<String>()

        func append(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                return
            }

            candidates.append(trimmed)
        }

        if let groups = Bundle.main.object(
            forInfoDictionaryKey: "ALTAppGroups"
        ) as? [String] {
            groups.forEach(append)
        }

        if let groups = entitlements?[
            "com.apple.security.application-groups"
        ] as? [String] {
            groups.forEach(append)
        }

        append(CampusWidgetNativeContract.appGroup)
        return candidates
    }

    private static func resolvedKeychainAccessGroup(
        entitlements: [String: Any]?
    ) -> String? {
        guard let entitlements else {
            return nil
        }

        if let teamId = entitlements[
            "com.apple.developer.team-identifier"
        ] as? String,
           !teamId.isEmpty {
            return "\(teamId).\(CampusWidgetNativeContract.keychainSharedSuffix)"
        }

        if let appId = entitlements["application-identifier"] as? String,
           let dotIndex = appId.firstIndex(of: ".") {
            let prefix = String(appId[..<dotIndex])
            if !prefix.isEmpty {
                return "\(prefix).\(CampusWidgetNativeContract.keychainSharedSuffix)"
            }
        }

        return nil
    }

    private static func readKeychainStatus(
        accessGroup: String?
    ) -> OSStatus {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: CampusWidgetNativeContract.keychainService,
            kSecAttrAccount as String: CampusWidgetNativeContract.snapshotKey,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }

        return SecItemCopyMatching(query as CFDictionary, nil)
    }
}

private enum CampusWidgetNativeDate {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    static func parse(_ value: String) -> Date? {
        formatter.date(from: value)
    }
}

final class WidgetChannelHandler: NSObject {
    private static var retainedInstance: WidgetChannelHandler?

    static func register(with messenger: FlutterBinaryMessenger) {
        let handler = WidgetChannelHandler()
        retainedInstance = handler

        let channel = FlutterMethodChannel(
            name: CampusWidgetNativeContract.channel,
            binaryMessenger: messenger
        )
        channel.setMethodCallHandler(handler.handle)
    }

    private func handle(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) {
        switch call.method {
        case "pushSnapshot":
            pushSnapshot(call.arguments, result: result)

        case "isSupported":
            result(true)

        case "getStatus":
            getStatus(result: result)

        case "requestPin":
            result("unsupported")

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func pushSnapshot(
        _ arguments: Any?,
        result: @escaping FlutterResult
    ) {
        guard let rawJSON = snapshotJSON(from: arguments) else {
            result(
                FlutterError(
                    code: "invalid_snapshot",
                    message: "pushSnapshot requires a v2 JSON snapshot",
                    details: nil
                )
            )
            return
        }

        guard
            let data = rawJSON.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any],
            let schemaVersion = dictionary["schemaVersion"] as? NSNumber,
            schemaVersion.intValue == 2
        else {
            result(
                FlutterError(
                    code: "invalid_snapshot_schema",
                    message: "Only schemaVersion 2 is supported",
                    details: nil
                )
            )
            return
        }

        guard CampusWidgetSharedStore.write(rawJSON) else {
            let diagnostic = CampusWidgetStorageDiagnostics.current()

            result(
                FlutterError(
                    code: "shared_storage_unavailable",
                    message:
                        "Neither App Group nor shared Keychain storage is available; "
                        + "appGroupsFound=\(diagnostic.appGroupsFound), "
                        + "keychainStatus=\(diagnostic.keychainStatus), "
                        + "teamIdPresent=\(diagnostic.teamIdPresent)",
                    details: nil
                )
            )
            return
        }

        WidgetCenter.shared.reloadAllTimelines()
        result(nil)
    }

    private func getStatus(result: @escaping FlutterResult) {
        let generatedAt = readGeneratedAt()

        WidgetCenter.shared.getCurrentConfigurations { widgetResult in
            switch widgetResult {
            case .success(let configurations):
                var installed = [
                    "small": 0,
                    "medium": 0,
                    "large": 0,
                ]

                for configuration in configurations
                    where configuration.kind
                        == CampusWidgetNativeContract.widgetKind {
                    switch configuration.family {
                    case .systemSmall:
                        installed["small", default: 0] += 1

                    case .systemMedium:
                        installed["medium", default: 0] += 1

                    case .systemLarge:
                        installed["large", default: 0] += 1

                    default:
                        break
                    }
                }

                var payload: [String: Any] = [
                    "pinSupported": true,
                    "installed": installed,
                ]

                if let generatedAt {
                    payload["generated_at"] = generatedAt
                    payload["generatedAt"] = generatedAt

                    if let date = CampusWidgetNativeDate.parse(generatedAt) {
                        payload["lastSnapshotAtMs"] = Int64(
                            date.timeIntervalSince1970 * 1000
                        )
                    }
                }

                DispatchQueue.main.async {
                    result(payload)
                }

            case .failure(let error):
                DispatchQueue.main.async {
                    result(
                        FlutterError(
                            code: "widget_status_failed",
                            message: error.localizedDescription,
                            details: nil
                        )
                    )
                }
            }
        }
    }

    private func readGeneratedAt() -> String? {
        guard
            let raw = CampusWidgetSharedStore.read(),
            let data = raw.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            return nil
        }

        return dictionary["generatedAt"] as? String
            ?? dictionary["generated_at"] as? String
    }

    private func snapshotJSON(from arguments: Any?) -> String? {
        if let raw = arguments as? String {
            return raw
        }

        guard let dictionary = arguments as? [String: Any] else {
            return nil
        }

        if let raw = dictionary["snapshot"] as? String {
            return raw
        }

        guard JSONSerialization.isValidJSONObject(dictionary) else {
            return nil
        }

        guard
            let data = try? JSONSerialization.data(
                withJSONObject: dictionary,
                options: []
            )
        else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }
}
