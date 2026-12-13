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

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "HH:mm"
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

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    static func weekday(_ date: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = Calendar.current.component(.weekday, from: date)
        return names[max(0, min(names.count - 1, weekday - 1))]
    }

    static func shortDate(_ date: Date) -> String {
        let calendar = Calendar.current
        return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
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
        let container = try decoder.container(keyedBy: CodingKeys.self)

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

    var fallbackTimeText: String {
        guard let startDate, let endDate else {
            return timeText
        }

        return "\(CampusWidgetDate.time(startDate))-\(CampusWidgetDate.time(endDate))"
    }
}

private struct WidgetDay: Decodable {
    let date: String
    let weekLabel: String
    let holidayName: String?
    let courses: [WidgetCourse]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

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
        let container = try decoder.container(keyedBy: CodingKeys.self)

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

    var startDate: Date? {
        CampusWidgetDate.parse(startAt)
    }

    var endDate: Date? {
        CampusWidgetDate.parse(endAt)
    }

    var isRelevant: Bool {
        guard let startDate else {
            return false
        }

        if let endDate {
            return endDate > Date()
        }

        return startDate > Date()
    }
}

private struct WidgetMetric: Decodable {
    let hasData: Bool
    let balance: String
    let value: String
    let low: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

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
        if !balance.isEmpty {
            return balance
        }

        if !value.isEmpty {
            return value
        }

        return "—"
    }
}

private struct WidgetNotices: Decodable {
    let unreadCount: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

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
    let emptyState: String?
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
        let container = try decoder.container(keyedBy: CodingKeys.self)

        schemaVersion = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 0

        generatedAt = try container.decodeIfPresent(
            String.self,
            forKey: .generatedAt
        )

        emptyState = try container.decodeIfPresent(
            String.self,
            forKey: .emptyState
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
        case emptyState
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
        emptyState: "noCache",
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
        emptyState: String?,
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
        self.emptyState = emptyState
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

    func allCourses() -> [WidgetCourse] {
        days
            .flatMap(\.courses)
            .sorted {
                guard
                    let lhs = $0.startDate,
                    let rhs = $1.startDate
                else {
                    return false
                }

                return lhs < rhs
            }
    }

    func nextCourse(at date: Date) -> WidgetCourse? {
        allCourses().first { course in
            guard let endDate = course.endDate else {
                return false
            }

            return endDate > date
        }
    }

    var emptyMessage: String {
        if let emptyStateText, !emptyStateText.isEmpty {
            return emptyStateText
        }

        switch emptyState {
        case "notLoggedIn":
            return "登录教务后显示课表"
        case "noCache":
            return "打开 App 加载课表"
        case "beforeSemester":
            return "学期尚未开始"
        case "afterSemester":
            return "本学期已结束"
        default:
            return "暂无课表"
        }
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

        for exam in snapshot.exams {
            append(exam.startDate)
            append(exam.endDate)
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

private struct WidgetCourseRow: Identifiable {
    let id: Int
    let course: WidgetCourse?
    let dateLabel: String?
}

private struct WidgetHero {
    let course: WidgetCourse?
    let isOngoing: Bool
    let status: String
    let pill: String
}

private struct CampusWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: CampusWidgetEntry

    private var accent: Color {
        let value = colorScheme == .dark
            ? entry.snapshot.theme?.accentDark
            : entry.snapshot.theme?.accentLight

        return Color(hex: value ?? "#0E7490")
    }

    private var surfaceColor: Color {
        colorScheme == .dark
            ? Color(hex: "#1C1D21")
            : Color(hex: "#FFFFFF")
    }

    private var blockColor: Color {
        colorScheme == .dark
            ? Color(hex: "#26272C")
            : Color(hex: "#F2F3F5")
    }

    private var trackColor: Color {
        colorScheme == .dark
            ? Color(hex: "#2E3036")
            : Color(hex: "#E4E6EB")
    }

    private var primaryColor: Color {
        colorScheme == .dark
            ? Color(hex: "#F2F2F4")
            : Color(hex: "#141518")
    }

    private var secondaryColor: Color {
        colorScheme == .dark
            ? Color(hex: "#A3A4AB")
            : Color(hex: "#5E6068")
    }

    private var warningColor: Color {
        colorScheme == .dark
            ? Color(hex: "#FF9A5C")
            : Color(hex: "#B8460E")
    }

    var body: some View {
        content
            .padding(family == .systemSmall ? 14 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(CampusWidgetContract.deepLink)
            .modifier(WidgetSurface(color: surfaceColor))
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

    private func hero(at date: Date) -> WidgetHero {
        let courses = entry.snapshot.allCourses()

        if let ongoing = courses.first(where: { $0.isOngoing(at: date) }) {
            let pill = ongoing.endDate.map {
                "\(CampusWidgetDate.time($0)) 下课"
            } ?? ongoing.fallbackTimeText

            return WidgetHero(
                course: ongoing,
                isOngoing: true,
                status: "进行中",
                pill: pill
            )
        }

        if let today = entry.snapshot.day(on: date),
           let nextToday = today.courses
               .filter({
                   guard let start = $0.startDate else {
                       return false
                   }

                   return start > date
               })
               .sorted(by: { lhs, rhs in
                   (lhs.startDate ?? .distantFuture)
                       < (rhs.startDate ?? .distantFuture)
               })
               .first {
            let pill = nextToday.startDate.map {
                "\(CampusWidgetDate.time($0)) 上课"
            } ?? nextToday.fallbackTimeText

            return WidgetHero(
                course: nextToday,
                isOngoing: false,
                status: "下一节课",
                pill: pill
            )
        }

        if let future = courses.first(where: {
            guard let start = $0.startDate else {
                return false
            }

            return start > date
        }) {
            let pill = future.startDate.map {
                "\(CampusWidgetDate.weekday($0)) \(CampusWidgetDate.time($0))"
            } ?? future.fallbackTimeText

            return WidgetHero(
                course: future,
                isOngoing: false,
                status: "下一节课",
                pill: pill
            )
        }

        let hasTodayCourses = entry.snapshot.day(on: date)?
            .courses
            .isEmpty == false

        return WidgetHero(
            course: nil,
            isOngoing: false,
            status: hasTodayCourses ? "今日已结束" : "下一节课",
            pill: hasTodayCourses ? "暂无后续课程" : "打开 App"
        )
    }

    @ViewBuilder
    private var smallContent: some View {
        let current = hero(at: entry.date)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(current.isOngoing ? accent : secondaryColor)
                    .frame(width: 6, height: 6)

                Text(current.status)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(
                        current.isOngoing ? accent : secondaryColor
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 4)

                Text(current.pill)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(accent.opacity(
                        colorScheme == .dark ? 0.14 : 0.08
                    ))
                    .clipShape(Capsule())
            }

            Spacer(minLength: 2)

            if let course = current.course {
                HStack(alignment: .top, spacing: 9) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(current.isOngoing ? accent : accent.opacity(0.55))
                        .frame(width: 4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(course.courseName)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(primaryColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .allowsTightening(true)

                        Text(course.fallbackTimeText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(
                                current.isOngoing ? accent : secondaryColor
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)

                        Text("地点  \(course.locationText)")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundColor(secondaryColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
            } else {
                Text(
                    entry.snapshot.schemaVersion == 2
                        ? entry.snapshot.emptyMessage
                        : "打开 App 更新组件"
                )
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(primaryColor)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var mediumContent: some View {
        let day = entry.snapshot.day(on: entry.date)
        let rows = mediumRows(at: entry.date)
        let holiday = day?.holidayName?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ) ?? ""

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(entry.snapshot.todayTitle)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(primaryColor)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(day?.weekLabel ?? entry.snapshot.weekLabel)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(secondaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if !holiday.isEmpty {
                    Text(holiday)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(accent.opacity(
                            colorScheme == .dark ? 0.14 : 0.08
                        ))
                        .clipShape(Capsule())
                }
            }

            if rows.isEmpty {
                Spacer(minLength: 0)

                Text(
                    holiday.isEmpty
                        ? entry.snapshot.emptyMessage
                        : holiday
                )
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(secondaryColor)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

                Spacer(minLength: 0)
            } else {
                ForEach(rows) { row in
                    if let course = row.course {
                        mediumCourseRow(course)
                    } else if let dateLabel = row.dateLabel {
                        Text(dateLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(secondaryColor)
                            .lineLimit(1)
                            .padding(.top, 2)
                    }
                }

                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func mediumCourseRow(_ course: WidgetCourse) -> some View {
        let ongoing = course.isOngoing(at: entry.date)

        HStack(spacing: 7) {
            Capsule()
                .fill(ongoing ? accent : accent.opacity(0.42))
                .frame(width: 4)

            Text(course.fallbackTimeText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(ongoing ? accent : secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(course.courseName)
                    .font(.system(size: 14, weight: ongoing ? .bold : .medium))
                    .foregroundColor(ongoing ? accent : primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)

                Text(course.locationText)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(ongoing ? accent : secondaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            Spacer(minLength: 2)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            ongoing
                ? accent.opacity(colorScheme == .dark ? 0.14 : 0.08)
                : Color.clear
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var largeContent: some View {
        let current = hero(at: entry.date)
        let exam = nearestExam(at: entry.date)
        let rows = largeRows(at: entry.date, hero: current.course)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("校园总览")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(primaryColor)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(entry.snapshot.todayTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(accent)
                    .lineLimit(1)

                Text(
                    entry.snapshot.day(on: entry.date)?.weekLabel
                        ?? entry.snapshot.weekLabel
                )
                .font(.system(size: 11, weight: .regular))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }

            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(current.isOngoing ? accent : accent.opacity(0.55))
                    .frame(width: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(current.status)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(
                            current.isOngoing ? accent : secondaryColor
                        )
                        .lineLimit(1)

                    if let course = current.course {
                        Text(course.courseName)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(primaryColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .allowsTightening(true)

                        Text(
                            "\(course.fallbackTimeText) · \(course.locationText)"
                        )
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(secondaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    } else {
                        Text(entry.snapshot.emptyMessage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(primaryColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }

            if let course = current.course,
               current.isOngoing,
               let startDate = course.startDate,
               let endDate = course.endDate,
               endDate > startDate {
                let progress = min(
                    1,
                    max(
                        0,
                        entry.date.timeIntervalSince(startDate)
                            / endDate.timeIntervalSince(startDate)
                    )
                )

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(trackColor)

                        Capsule()
                            .fill(accent)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 4)
            }

            if !rows.isEmpty {
                Text("接下来")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(secondaryColor)
                    .lineLimit(1)

                ForEach(rows) { row in
                    if let course = row.course {
                        largeCourseRow(course)
                    } else if let dateLabel = row.dateLabel {
                        Text(dateLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(secondaryColor)
                            .lineLimit(1)
                    }
                }
            }

            if let exam {
                HStack(spacing: 7) {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(accent)

                    Text("最近考试")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(accent)
                        .lineLimit(1)

                    Text(exam.courseName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(primaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Spacer(minLength: 2)

                    Text(exam.timeText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(secondaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(accent.opacity(
                    colorScheme == .dark ? 0.14 : 0.08
                ))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                metricTile(
                    title: "校园卡",
                    value: entry.snapshot.campusCard.displayValue,
                    warning: entry.snapshot.campusCard.low
                )

                metricTile(
                    title: "寝室电费",
                    value: entry.snapshot.electricity.displayValue,
                    warning: entry.snapshot.electricity.low
                )

                noticeTile
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func largeCourseRow(_ course: WidgetCourse) -> some View {
        HStack(spacing: 7) {
            Text(course.fallbackTimeText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 72, alignment: .leading)

            Text(course.courseName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(primaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Spacer(minLength: 2)

            Text(course.locationText)
                .font(.system(size: 11, weight: .regular))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
    }

    @ViewBuilder
    private func metricTile(
        title: String,
        value: String,
        warning: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .regular))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Text(value)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(warning ? warningColor : primaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(warning ? warningColor.opacity(0.14) : blockColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var noticeTile: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("未读公告")
                .font(.system(size: 10, weight: .regular))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Text("\(entry.snapshot.notices.unreadCount)")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(
                    entry.snapshot.notices.unreadCount > 0
                        ? accent
                        : primaryColor
                )
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            entry.snapshot.notices.unreadCount > 0
                ? accent.opacity(colorScheme == .dark ? 0.14 : 0.08)
                : blockColor
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func mediumRows(at date: Date) -> [WidgetCourseRow] {
        let all = entry.snapshot.allCourses()
        let todayKey = CampusWidgetDate.key(for: date)
        var rows = [WidgetCourseRow]()
        var nextId = 0

        let todayCourses = all.filter { course in
            guard
                let start = course.startDate,
                let end = course.endDate
            else {
                return false
            }

            return CampusWidgetDate.key(for: start) == todayKey && end > date
        }

        for course in todayCourses {
            rows.append(
                WidgetCourseRow(
                    id: nextId,
                    course: course,
                    dateLabel: nil
                )
            )
            nextId += 1
        }

        let futureDays = entry.snapshot.days
            .sorted { $0.date < $1.date }
            .filter { $0.date > todayKey }

        for day in futureDays {
            let courses = day.courses.filter {
                guard let end = $0.endDate else {
                    return false
                }

                return end > date
            }

            guard !courses.isEmpty else {
                continue
            }

            let dateLabel = courses.first?.startDate.map {
                "\(CampusWidgetDate.weekday($0)) \(CampusWidgetDate.shortDate($0))"
            }

            rows.append(
                WidgetCourseRow(
                    id: nextId,
                    course: nil,
                    dateLabel: dateLabel
                )
            )
            nextId += 1

            for course in courses {
                rows.append(
                    WidgetCourseRow(
                        id: nextId,
                        course: course,
                        dateLabel: nil
                    )
                )
                nextId += 1
            }
        }

        var result = Array(rows.prefix(5))
        while result.last?.course == nil {
            result.removeLast()
        }

        return result
    }

    private func largeRows(
        at date: Date,
        hero: WidgetCourse?
    ) -> [WidgetCourseRow] {
        let remaining = entry.snapshot.allCourses().filter {
            guard let end = $0.endDate else {
                return false
            }

            return end > date
        }

        let startIndex: Int
        if let hero,
           let heroStart = hero.startDate {
            startIndex = remaining.firstIndex {
                $0.startDate == heroStart
                    && $0.courseName == hero.courseName
            }.map { $0 + 1 } ?? 0
        } else {
            startIndex = 0
        }

        let courses = Array(remaining.dropFirst(startIndex))
        var rows = [WidgetCourseRow]()
        var nextId = 100

        for course in courses.prefix(4) {
            let dateLabel: String?
            if let startDate = course.startDate,
               CampusWidgetDate.key(for: startDate)
                   != CampusWidgetDate.key(for: date) {
                dateLabel = "\(CampusWidgetDate.weekday(startDate)) \(CampusWidgetDate.shortDate(startDate))"
            } else {
                dateLabel = nil
            }

            if let dateLabel,
               rows.last?.dateLabel != dateLabel {
                rows.append(
                    WidgetCourseRow(
                        id: nextId,
                        course: nil,
                        dateLabel: dateLabel
                    )
                )
                nextId += 1
            }

            rows.append(
                WidgetCourseRow(
                    id: nextId,
                    course: course,
                    dateLabel: nil
                )
            )
            nextId += 1
        }

        var result = Array(rows.prefix(4))
        while result.last?.course == nil {
            result.removeLast()
        }

        return result
    }

    private func nearestExam(at date: Date) -> WidgetExam? {
        entry.snapshot.exams.first { exam in
            guard let start = exam.startDate else {
                return false
            }

            if let end = exam.endDate {
                return end > date
            }

            return start > date
        }
    }
}

private struct WidgetSurface: ViewModifier {
    let color: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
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
