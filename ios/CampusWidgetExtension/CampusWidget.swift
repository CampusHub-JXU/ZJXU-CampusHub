import Security
import SwiftUI
import WidgetKit

private enum CampusWidgetContract {
    static let kind = "edu.zjxu.jxucampushub.campus_widget"
    static let appGroup = "group.edu.zjxu.jxucampushub"
    static let keychainService = "edu.zjxu.jxucampushub.widget"
    static let keychainSharedSuffix = "edu.zjxu.jxucampushub.shared"
    static let snapshotKey = "campus_widget_snapshot_v2"
    static let deepLink = URL(
        string: "jxucampushub://action/schedule.today"
    )!
}

private enum CampusWidgetSharedReader {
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
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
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

        append(CampusWidgetContract.appGroup)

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
            return "\(teamId).\(CampusWidgetContract.keychainSharedSuffix)"
        }

        if let appId = entitlements["application-identifier"] as? String,
           let dotIndex = appId.firstIndex(of: ".") {
            let prefix = String(appId[..<dotIndex])
            if !prefix.isEmpty {
                return "\(prefix).\(CampusWidgetContract.keychainSharedSuffix)"
            }
        }

        return nil
    }

    static func readSnapshotJSON() -> String? {
        for group in resolvedAppGroups() {
            if let defaults = UserDefaults(suiteName: group),
               let value = defaults.string(
                   forKey: CampusWidgetContract.snapshotKey
               ),
               !value.isEmpty {
                return value
            }
        }

        if let value = readKeychain(accessGroup: resolvedKeychainAccessGroup()),
           !value.isEmpty {
            return value
        }

        return readKeychain(accessGroup: nil)
    }

    private static func readKeychain(accessGroup: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: CampusWidgetContract.keychainService,
            kSecAttrAccount as String: CampusWidgetContract.snapshotKey,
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

private enum CampusWidgetDate {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    static func parse(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else {
            return nil
        }
        return formatter.date(from: value)
    }

    static func key(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

private struct WidgetCourse: Decodable {
    let startAt: String
    let endAt: String
    let timeText: String
    let lessonText: String
    let courseName: String
    let locationText: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        startAt = try container.decodeIfPresent(
            String.self,
            forKey: .startAt
        ) ?? ""

        endAt = try container.decodeIfPresent(
            String.self,
            forKey: .endAt
        ) ?? ""

        timeText = try container.decodeIfPresent(
            String.self,
            forKey: .timeText
        ) ?? ""

        lessonText = try container.decodeIfPresent(
            String.self,
            forKey: .lessonText
        ) ?? ""

        courseName = try container.decodeIfPresent(
            String.self,
            forKey: .courseName
        ) ?? "未命名课程"

        locationText = try container.decodeIfPresent(
            String.self,
            forKey: .locationText
        ) ?? "地点待定"
    }

    private enum CodingKeys: String, CodingKey {
        case startAt
        case endAt
        case timeText
        case lessonText
        case courseName
        case locationText
    }

    var startDate: Date? {
        CampusWidgetDate.parse(startAt)
    }

    var endDate: Date? {
        CampusWidgetDate.parse(endAt)
    }

    func isOngoing(at date: Date) -> Bool {
        guard let startDate, let endDate else {
            return false
        }
        return startDate <= date && date < endDate
    }
}

private struct WidgetDay: Decodable {
    let date: String
    let weekLabel: String
    let holidayName: String?
    let courses: [WidgetCourse]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        date = try container.decodeIfPresent(
            String.self,
            forKey: .date
        ) ?? ""

        weekLabel = try container.decodeIfPresent(
            String.self,
            forKey: .weekLabel
        ) ?? ""

        holidayName = try container.decodeIfPresent(
            String.self,
            forKey: .holidayName
        )

        courses = try container.decodeIfPresent(
            [WidgetCourse].self,
            forKey: .courses
        ) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case date
        case weekLabel
        case holidayName
        case courses
    }
}

private struct WidgetExam: Decodable {
    let startAt: String
    let endAt: String
    let timeText: String
    let courseName: String
    let locationText: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        startAt = try container.decodeIfPresent(
            String.self,
            forKey: .startAt
        ) ?? ""

        endAt = try container.decodeIfPresent(
            String.self,
            forKey: .endAt
        ) ?? ""

        timeText = try container.decodeIfPresent(
            String.self,
            forKey: .timeText
        ) ?? ""

        courseName = try container.decodeIfPresent(
            String.self,
            forKey: .courseName
        ) ?? "考试"

        locationText = try container.decodeIfPresent(
            String.self,
            forKey: .locationText
        ) ?? "地点待定"
    }

    private enum CodingKeys: String, CodingKey {
        case startAt
        case endAt
        case timeText
        case courseName
        case locationText
    }
}

private struct WidgetMetric: Decodable {
    let hasData: Bool
    let balance: String
    let value: String
    let low: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        hasData = try container.decodeIfPresent(
            Bool.self,
            forKey: .hasData
        ) ?? false

        balance = try container.decodeIfPresent(
            String.self,
            forKey: .balance
        ) ?? ""

        value = try container.decodeIfPresent(
            String.self,
            forKey: .value
        ) ?? ""

        low = try container.decodeIfPresent(
            Bool.self,
            forKey: .low
        ) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case hasData
        case balance
        case value
        case low
    }

    static let empty = WidgetMetric(
        hasData: false,
        balance: "",
        value: "",
        low: false
    )

    private init(
        hasData: Bool,
        balance: String,
        value: String,
        low: Bool
    ) {
        self.hasData = hasData
        self.balance = balance
        self.value = value
        self.low = low
    }

    var displayValue: String {
        if balance.isEmpty == false {
            return balance
        }
        if value.isEmpty == false {
            return value
        }
        return "—"
    }
}

private struct WidgetNotices: Decodable {
    let unreadCount: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        unreadCount = try container.decodeIfPresent(
            Int.self,
            forKey: .unreadCount
        ) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case unreadCount
    }

    static let empty = WidgetNotices(unreadCount: 0)

    private init(unreadCount: Int) {
        self.unreadCount = unreadCount
    }
}

private struct WidgetTheme: Decodable {
    let accentLight: String?
    let accentDark: String?
}

private struct WidgetSnapshot: Decodable {
    let schemaVersion: Int
    let generatedAt: String?
    let emptyStateText: String?
    let todayTitle: String
    let weekLabel: String
    let days: [WidgetDay]
    let exams: [WidgetExam]
    let campusCard: WidgetMetric
    let electricity: WidgetMetric
    let notices: WidgetNotices
    let theme: WidgetTheme?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        schemaVersion = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 0

        generatedAt = try container.decodeIfPresent(
            String.self,
            forKey: .generatedAt
        )

        emptyStateText = try container.decodeIfPresent(
            String.self,
            forKey: .emptyStateText
        )

        todayTitle = try container.decodeIfPresent(
            String.self,
            forKey: .todayTitle
        ) ?? "今天"

        weekLabel = try container.decodeIfPresent(
            String.self,
            forKey: .weekLabel
        ) ?? ""

        days = try container.decodeIfPresent(
            [WidgetDay].self,
            forKey: .days
        ) ?? []

        exams = try container.decodeIfPresent(
            [WidgetExam].self,
            forKey: .exams
        ) ?? []

        campusCard = try container.decodeIfPresent(
            WidgetMetric.self,
            forKey: .campusCard
        ) ?? .empty

        electricity = try container.decodeIfPresent(
            WidgetMetric.self,
            forKey: .electricity
        ) ?? .empty

        notices = try container.decodeIfPresent(
            WidgetNotices.self,
            forKey: .notices
        ) ?? .empty

        theme = try container.decodeIfPresent(
            WidgetTheme.self,
            forKey: .theme
        )
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case generatedAt
        case emptyStateText
        case todayTitle
        case weekLabel
        case days
        case exams
        case campusCard
        case electricity
        case notices
        case theme
    }

    static let empty = WidgetSnapshot(
        schemaVersion: 2,
        generatedAt: nil,
        emptyStateText: "打开 App 加载课表",
        todayTitle: "今天",
        weekLabel: "",
        days: [],
        exams: [],
        campusCard: .empty,
        electricity: .empty,
        notices: .empty,
        theme: nil
    )

    private init(
        schemaVersion: Int,
        generatedAt: String?,
        emptyStateText: String?,
        todayTitle: String,
        weekLabel: String,
        days: [WidgetDay],
        exams: [WidgetExam],
        campusCard: WidgetMetric,
        electricity: WidgetMetric,
        notices: WidgetNotices,
        theme: WidgetTheme?
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.emptyStateText = emptyStateText
        self.todayTitle = todayTitle
        self.weekLabel = weekLabel
        self.days = days
        self.exams = exams
        self.campusCard = campusCard
        self.electricity = electricity
        self.notices = notices
        self.theme = theme
    }

    func day(on date: Date) -> WidgetDay? {
        let key = CampusWidgetDate.key(for: date)
        return days.first { $0.date == key }
    }

    func nextCourse(at date: Date) -> WidgetCourse? {
        for day in days {
            for course in day.courses {
                guard let endDate = course.endDate else {
                    continue
                }

                if endDate > date {
                    return course
                }
            }
        }
        return nil
    }
}

private struct CampusWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct CampusWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CampusWidgetEntry {
        CampusWidgetEntry(
            date: Date(),
            snapshot: .empty
        )
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (CampusWidgetEntry) -> Void
    ) {
        completion(
            CampusWidgetEntry(
                date: Date(),
                snapshot: loadSnapshot()
            )
        )
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<CampusWidgetEntry>) -> Void
    ) {
        let now = Date()
        let snapshot = loadSnapshot()
        let dates = timelineDates(snapshot: snapshot, now: now)

        let entries = dates.map {
            CampusWidgetEntry(date: $0, snapshot: snapshot)
        }

        let nextRefresh = Calendar.current.date(
            byAdding: .hour,
            value: 6,
            to: now
        ) ?? now.addingTimeInterval(6 * 60 * 60)

        completion(
            Timeline(
                entries: entries,
                policy: .after(nextRefresh)
            )
        )
    }

    private func loadSnapshot() -> WidgetSnapshot {
        guard
            let rawJSON = CampusWidgetSharedReader.readSnapshotJSON(),
            let data = rawJSON.data(using: .utf8),
            let snapshot = try? JSONDecoder().decode(
                WidgetSnapshot.self,
                from: data
            ),
            snapshot.schemaVersion == 2
        else {
            return .empty
        }

        return snapshot
    }

    private func timelineDates(
        snapshot: WidgetSnapshot,
        now: Date
    ) -> [Date] {
        let horizon = now.addingTimeInterval(7 * 24 * 60 * 60)
        var timestamps = Set<Int>()

        func append(_ date: Date?) {
            guard let date, date >= now, date <= horizon else {
                return
            }
            timestamps.insert(Int(date.timeIntervalSince1970))
        }

        append(now)

        for day in snapshot.days {
            for course in day.courses {
                append(course.startDate)
                append(course.endDate)
            }
        }

        if let tomorrow = Calendar.current.date(
            byAdding: .day,
            value: 1,
            to: now
        ) {
            append(Calendar.current.startOfDay(for: tomorrow))
        }

        return timestamps
            .sorted()
            .map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}

private struct CampusWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: CampusWidgetEntry

    var body: some View {
        content
            .padding(12)
            .widgetURL(CampusWidgetContract.deepLink)
            .modifier(
                WidgetSurface(
                    color: colorScheme == .dark
                        ? Color(red: 0.08, green: 0.10, blue: 0.12)
                        : Color(red: 0.97, green: 0.98, blue: 0.98)
                )
            )
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall:
            smallContent

        case .systemMedium:
            mediumContent

        case .systemLarge:
            largeContent

        default:
            mediumContent
        }
    }

    private var accent: Color {
        let hex = colorScheme == .dark
            ? entry.snapshot.theme?.accentDark
            : entry.snapshot.theme?.accentLight

        return Color(hex: hex ?? "#0E7490")
    }

    @ViewBuilder
    private var smallContent: some View {
        let course = entry.snapshot.nextCourse(at: entry.date)

        VStack(alignment: .leading, spacing: 6) {
            Label("下一节课", systemImage: "calendar")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(accent)
                .lineLimit(1)

            Spacer(minLength: 0)

            if let course {
                Text(course.courseName)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                Text(
                    course.isOngoing(at: entry.date)
                        ? "进行中 · \(course.timeText)"
                        : course.timeText
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Text(course.locationText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            } else {
                Text(
                    entry.snapshot.emptyStateText
                        ?? "今天没有后续课程"
                )
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var mediumContent: some View {
        let day = entry.snapshot.day(on: entry.date)
        let courses = day?.courses ?? []

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.snapshot.todayTitle)
                    .font(.system(size: 17, weight: .bold))

                Spacer()

                Text(day?.weekLabel ?? entry.snapshot.weekLabel)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            if let holidayName = day?.holidayName {
                Text(holidayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(accent)
            }

            if courses.isEmpty {
                Spacer(minLength: 0)

                Text(
                    day?.holidayName
                        ?? entry.snapshot.emptyStateText
                        ?? "今天没有课程"
                )
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.secondary)

                Spacer(minLength: 0)
            } else {
                ForEach(
                    Array(courses.prefix(4).enumerated()),
                    id: \.offset
                ) { item in
                    let course = item.element

                    HStack(spacing: 8) {
                        Text(course.timeText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(
                                course.isOngoing(at: entry.date)
                                    ? accent
                                    : .secondary
                            )
                            .frame(width: 78, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(course.courseName)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)

                            Text(course.locationText)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var largeContent: some View {
        let day = entry.snapshot.day(on: entry.date)
        let nextCourse = entry.snapshot.nextCourse(at: entry.date)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("校园总览")
                        .font(.system(size: 20, weight: .bold))

                    Text(day?.weekLabel ?? entry.snapshot.weekLabel)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Spacer()

                Text(entry.snapshot.todayTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(accent)
            }

            if let nextCourse {
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        nextCourse.isOngoing(at: entry.date)
                            ? "当前课程"
                            : "下一节课"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(accent)

                    Text(nextCourse.courseName)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(2)

                    Text(
                        "\(nextCourse.timeText) · "
                            + nextCourse.locationText
                    )
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                }
            } else {
                Text(
                    entry.snapshot.emptyStateText
                        ?? "今天没有后续课程"
                )
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.secondary)
            }

            HStack(spacing: 8) {
                metric(
                    title: "校园卡",
                    value: entry.snapshot.campusCard.displayValue,
                    warning: entry.snapshot.campusCard.low
                )

                metric(
                    title: "宿舍电量",
                    value: entry.snapshot.electricity.displayValue,
                    warning: entry.snapshot.electricity.low
                )
            }

            HStack(spacing: 8) {
                Text("考试 \(entry.snapshot.exams.count)")
                Text("通知 \(entry.snapshot.notices.unreadCount)")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
        }
    }

    private func metric(
        title: String,
        value: String,
        warning: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(warning ? .orange : .primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(accent.opacity(0.10))
        .cornerRadius(10)
    }
}

private struct WidgetSurface: ViewModifier {
    let color: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            content.containerBackground(for: .widget) {
                color
            }
        } else {
            content.background(color)
        }
    }
}

private extension Color {
    init(hex: String) {
        let value = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0
        Scanner(string: value).scanHexInt64(&rgb)

        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: 1
        )
    }
}

struct CampusWidget: Widget {
    let kind = CampusWidgetContract.kind

    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: kind,
            provider: CampusWidgetProvider()
        ) { entry in
            CampusWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("CampusHub")
        .description("查看下一节课、今日课表和校园状态")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
        ])
    }
}

@main
struct CampusWidgetBundle: WidgetBundle {
    var body: some Widget {
        CampusWidget()
    }
}
