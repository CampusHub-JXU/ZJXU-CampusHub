import Flutter
import Foundation
import UIKit
import WidgetKit

private enum CampusWidgetNativeContract {
    static let channel = "edu.zjxu.jxucampushub/widget"
    static let appGroup = "group.edu.zjxu.jxucampushub"
    static let snapshotKey = "campus_widget_snapshot_v2"
    static let widgetKind = "edu.zjxu.jxucampushub.campus_widget"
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

    private lazy var sharedDefaults: UserDefaults? = {
        UserDefaults(suiteName: CampusWidgetNativeContract.appGroup)
    }()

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

        guard let defaults = sharedDefaults else {
            result(
                FlutterError(
                    code: "app_group_unavailable",
                    message: "App Group UserDefaults is unavailable",
                    details: nil
                )
            )
            return
        }

        defaults.set(rawJSON, forKey: CampusWidgetNativeContract.snapshotKey)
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
                    where configuration.kind == CampusWidgetNativeContract.widgetKind {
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
            let raw = sharedDefaults?.string(
                forKey: CampusWidgetNativeContract.snapshotKey
            ),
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
