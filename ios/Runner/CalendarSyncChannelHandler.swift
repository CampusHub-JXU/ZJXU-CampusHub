import CoreFoundation
import EventKit
import Flutter
import Foundation

final class CalendarSyncChannelHandler {
    static let channelName = "edu.zjxu.jxucampushub/calendar_sync"

    private enum Method {
        static let checkPermissions = "checkPermissions"
        static let requestPermissions = "requestPermissions"
        static let createOrGetLocalCalendar = "createOrGetLocalCalendar"
        static let listWritableCalendars = "listWritableCalendars"
        static let listOwnedEventCalendars = "listOwnedEventCalendars"
        static let scanOwnedEvents = "scanOwnedEvents"
        static let queryOwnedEvents = "queryOwnedEvents"
        static let upsertEventBatch = "upsertEventBatch"
        static let deleteOwnedEventsByIds = "deleteOwnedEventsByIds"

        // 现有 Dart 通道还声明了该兼容方法。
        static let muteLegacyOwnedReminders = "muteLegacyOwnedReminders"
    }

    private enum ErrorCode {
        static let permissionDenied = "permission_denied"
        static let invalidArgs = "invalid_args"
        static let providerUnavailable = "provider_unavailable"
        static let calendarUnavailable = "calendar_unavailable"
        static let ownershipConflict = "ownership_conflict"
        static let batchFailed = "batch_failed"
        static let unsupported = "unsupported"
        static let requestsInFlight = "requests_in_flight"
    }

    private struct NativeError: Error {
        let code: String
        let message: String
    }

    private struct EventInput {
        let opaqueId: String
        let title: String
        let location: String
        let startDate: Date
        let endDate: Date
        let reminderMinutes: Int?
        let timeZone: TimeZone
    }

    private struct EventCollection {
        let events: [EKEvent]
        let truncated: Bool
    }

    private struct UpsertPlan {
        let input: EventInput
        let event: EKEvent
        let inserted: Bool
    }

    private static let markerPrefix = "jxucampushub://calendar-event/"
    private static let localCalendarTitle = "嘉兴大学课程"

    private static let maxBatchEvents = 100
    private static let maxQueryOpaqueIds = 500
    private static let maxScanRows = 10_000
    private static let maxTitleLength = 512
    private static let maxLocationLength = 1_024
    private static let maxTimeZoneLength = 64
    private static let maxReminderMinutes = 10_080

    private static let localCalendarIdentifierKey =
        "jxucampushub.calendar.local.identifier"

    private static let calendarIdentifierToIdKey =
        "jxucampushub.calendar.identifier_to_id"
    private static let calendarIdToIdentifierKey =
        "jxucampushub.calendar.id_to_identifier"
    private static let nextCalendarIdKey =
        "jxucampushub.calendar.next_id"

    private static let eventIdentifierToIdKey =
        "jxucampushub.event.identifier_to_id"
    private static let eventIdToIdentifierKey =
        "jxucampushub.event.id_to_identifier"
    private static let opaqueIdToIdentifierKey =
        "jxucampushub.event.opaque_to_identifier"
    private static let nextEventIdKey =
        "jxucampushub.event.next_id"

    private let channel: FlutterMethodChannel
    private let workQueue = DispatchQueue(
        label: "edu.zjxu.jxucampushub.calendar-sync",
        qos: .utility
    )
    private let defaults = UserDefaults.standard

    // 只在 workQueue 上访问。
    private var workerEventStore: EKEventStore?
    private var permissionRequestInFlight = false

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(
            name: Self.channelName,
            binaryMessenger: messenger
        )

        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(
                    FlutterError(
                        code: ErrorCode.providerUnavailable,
                        message: "calendar handler unavailable",
                        details: nil
                    )
                )
                return
            }

            self.workQueue.async {
                self.handle(call, result: result)
            }
        }
    }

    private func handle(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) {
        switch call.method {
        case Method.checkPermissions:
            result(Self.hasCalendarAccess())

        case Method.requestPermissions:
            requestPermissions(result)

        default:
            guard Self.hasCalendarAccess() else {
                result(
                    FlutterError(
                        code: ErrorCode.permissionDenied,
                        message: "calendar permission not granted",
                        details: nil
                    )
                )
                return
            }

            do {
                switch call.method {
                case Method.createOrGetLocalCalendar:
                    result(try createOrGetLocalCalendar())

                case Method.listWritableCalendars:
                    result(try listWritableCalendars())

                case Method.listOwnedEventCalendars:
                    result(try listOwnedEventCalendars())

                case Method.scanOwnedEvents:
                    result(try scanOwnedEvents(call.arguments))

                case Method.queryOwnedEvents:
                    result(try queryOwnedEvents(call.arguments))

                case Method.upsertEventBatch:
                    result(try upsertEventBatch(call.arguments))

                case Method.deleteOwnedEventsByIds:
                    result(try deleteOwnedEventsByIds(call.arguments))

                case Method.muteLegacyOwnedReminders:
                    result(try muteLegacyOwnedReminders())

                default:
                    result(FlutterMethodNotImplemented)
                }
            } catch let error as NativeError {
                result(
                    FlutterError(
                        code: error.code,
                        message: error.message,
                        details: nil
                    )
                )
            } catch {
                result(
                    FlutterError(
                        code: ErrorCode.providerUnavailable,
                        message: "calendar operation failed",
                        details: nil
                    )
                )
            }
        }
    }

    private static func hasCalendarAccess() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)

        if #available(iOS 17.0, *) {
            return status == .fullAccess
        }

        return status == .authorized
    }

    private func requestPermissions(_ result: @escaping FlutterResult) {
        if Self.hasCalendarAccess() {
            result(true)
            return
        }

        if permissionRequestInFlight {
            result(
                FlutterError(
                    code: ErrorCode.requestsInFlight,
                    message: "a permission request is already in progress",
                    details: nil
                )
            )
            return
        }

        permissionRequestInFlight = true

        DispatchQueue.main.async { [weak self] in
            guard let self else {
                result(false)
                return
            }

            let requestStore = EKEventStore()

            let completion: (Bool, Error?) -> Void = {
                [weak self] granted, _ in
                _ = requestStore

                self?.workQueue.async {
                    guard let self else {
                        result(false)
                        return
                    }

                    self.permissionRequestInFlight = false
                    self.workerEventStore = nil
                    result(granted && Self.hasCalendarAccess())
                }
            }

            if #available(iOS 17.0, *) {
                requestStore.requestFullAccessToEvents(completion: completion)
            } else {
                requestStore.requestAccess(
                    to: .event,
                    completion: completion
                )
            }
        }
    }

    private func eventStoreOnWorker() -> EKEventStore {
        if let workerEventStore {
            return workerEventStore
        }

        let eventStore = EKEventStore()
        workerEventStore = eventStore
        return eventStore
    }

    private static func isWritableCalendarSource(_ source: EKSource) -> Bool {
        switch source.sourceType {
        case .local, .calDAV, .exchange:
            return true
        default:
            return false
        }
    }

    private func candidateSourcesForDedicatedCalendar(
        in eventStore: EKEventStore
    ) -> [EKSource] {
        var ordered = [EKSource]()
        var seen = Set<String>()

        func appendIfEligible(_ source: EKSource?) {
            guard let source, Self.isWritableCalendarSource(source) else {
                return
            }
            if seen.insert(source.sourceIdentifier).inserted {
                ordered.append(source)
            }
        }

        // Prefer the user's active default calendar source (e.g., iCloud CalDAV
        // when iCloud Calendars is enabled, where iOS hides the .local source).
        appendIfEligible(eventStore.defaultCalendarForNewEvents?.source)

        for source in eventStore.sources where source.sourceType == .local {
            appendIfEligible(source)
        }
        for source in eventStore.sources where source.sourceType == .calDAV {
            appendIfEligible(source)
        }
        for source in eventStore.sources where source.sourceType == .exchange {
            appendIfEligible(source)
        }

        return ordered
    }

    private func createOrGetLocalCalendar() throws -> [String: Any] {
        let eventStore = eventStoreOnWorker()

        if let identifier = defaults.string(
            forKey: Self.localCalendarIdentifierKey
        ),
           let calendar = eventStore.calendar(withIdentifier: identifier),
           calendar.allowsContentModifications {
            let id = try stableCalendarId(for: calendar)
            return [
                "id": id,
                "displayName": calendar.title
            ]
        }

        if let existing = eventStore.calendars(for: .event).first(where: {
            $0.allowsContentModifications &&
                $0.title == Self.localCalendarTitle
        }) {
            defaults.set(
                existing.calendarIdentifier,
                forKey: Self.localCalendarIdentifierKey
            )
            let id = try stableCalendarId(for: existing)
            return [
                "id": id,
                "displayName": existing.title
            ]
        }

        let candidateSources = candidateSourcesForDedicatedCalendar(
            in: eventStore
        )
        guard !candidateSources.isEmpty else {
            throw NativeError(
                code: ErrorCode.calendarUnavailable,
                message: "no writable calendar source available"
            )
        }

        var createdCalendar: EKCalendar?
        for source in candidateSources {
            let calendar = EKCalendar(
                for: .event,
                eventStore: eventStore
            )
            calendar.title = Self.localCalendarTitle
            calendar.source = source

            do {
                try eventStore.saveCalendar(calendar, commit: true)
                if calendar.allowsContentModifications {
                    createdCalendar = calendar
                    break
                }
            } catch {
                continue
            }
        }

        guard let calendar = createdCalendar else {
            throw NativeError(
                code: ErrorCode.calendarUnavailable,
                message: "dedicated calendar creation failed"
            )
        }

        defaults.set(
            calendar.calendarIdentifier,
            forKey: Self.localCalendarIdentifierKey
        )

        let id = try stableCalendarId(for: calendar)
        return [
            "id": id,
            "displayName": calendar.title
        ]
    }

    private func listWritableCalendars() throws -> [[String: Any]] {
        let calendars = eventStoreOnWorker()
            .calendars(for: .event)
            .filter(\.allowsContentModifications)

        var result = [[String: Any]]()

        for calendar in calendars {
            let title = calendar.title.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !title.isEmpty else {
                continue
            }

            let id = try stableCalendarId(for: calendar)

            // 不返回 source.title，避免把账户名或邮箱暴露给 Dart。
            result.append([
                "id": id,
                "displayName": title
            ])
        }

        return result
    }

    private func listOwnedEventCalendars() throws -> [String: Any] {
        let eventStore = eventStoreOnWorker()
        let calendars = eventStore.calendars(for: .event)
        let collection = collectEvents(
            in: calendars,
            maxUniqueEvents: Self.maxScanRows
        )

        var ownedCalendars = [String: EKCalendar]()
        var truncated = collection.truncated

        for event in collection.events {
            guard isPotentialMarker(event) else {
                continue
            }

            guard Self.opaqueId(from: event) != nil,
                  let calendar = event.calendar,
                  !calendar.calendarIdentifier.isEmpty else {
                continue
            }

            ownedCalendars[calendar.calendarIdentifier] = calendar

            if ownedCalendars.count > 300 {
                truncated = true
                break
            }
        }

        let rows = try ownedCalendars.values
            .sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title)
                    == .orderedAscending
            }
            .prefix(300)
            .map { calendar -> [String: Any] in
                var row: [String: Any] = [
                    "calendarId": try stableCalendarId(for: calendar),
                    "writable": calendar.allowsContentModifications
                ]

                let title = calendar.title.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                if !title.isEmpty {
                    row["displayName"] = title
                }

                return row
            }

        var payload: [String: Any] = [
            "calendars": Array(rows),
            "complete": !truncated
        ]

        if truncated {
            payload["reason"] = "scanLimit"
        }

        return payload
    }

    private func scanOwnedEvents(_ rawArguments: Any?) throws -> [String: Any] {
        let arguments = try argumentMap(rawArguments)
        let calendarId = try requiredPositiveInt(
            arguments["calendarId"],
            name: "calendarId"
        )

        guard let calendarIdentifier = mappedCalendarIdentifier(
            for: calendarId
        ),
        let calendar = eventStoreOnWorker().calendar(
            withIdentifier: calendarIdentifier
        ) else {
            return incompleteEventScan(reason: "calendarUnavailable")
        }

        let collection = collectEvents(
            in: [calendar],
            maxUniqueEvents: Self.maxScanRows
        )

        var rows = [[String: Any]]()
        var seenPairs = Set<String>()
        var invalid = false

        for event in collection.events {
            guard event.calendar?.calendarIdentifier
                    == calendar.calendarIdentifier else {
                continue
            }

            guard isPotentialMarker(event) else {
                continue
            }

            guard let opaqueId = Self.opaqueId(from: event),
                  let eventIdentifier = event.eventIdentifier,
                  !eventIdentifier.isEmpty else {
                invalid = true
                continue
            }

            let pair = "\(opaqueId)\u{0000}\(eventIdentifier)"
            if !seenPairs.insert(pair).inserted {
                invalid = true
                continue
            }

            let eventId: Int
            do {
                eventId = try stableEventId(for: event)
            } catch {
                invalid = true
                continue
            }

            rows.append([
                "opaqueId": opaqueId,
                "eventId": eventId
            ])
        }

        var payload: [String: Any] = [
            "events": rows,
            "complete": !collection.truncated && !invalid
        ]

        if collection.truncated {
            payload["reason"] = "scanLimit"
        } else if invalid {
            payload["reason"] = "unavailable"
        }

        return payload
    }

    private func queryOwnedEvents(_ rawArguments: Any?) throws
        -> [[String: Any]] {
        let arguments = try argumentMap(rawArguments)
        let calendarId = try requiredPositiveInt(
            arguments["calendarId"],
            name: "calendarId"
        )
        let requestedOpaqueIds = try parseOpaqueIds(
            arguments["opaqueIds"]
        )

        if requestedOpaqueIds?.isEmpty == true {
            return []
        }

        let calendar = try calendar(
            for: calendarId,
            requireWritable: false
        )

        let collection = collectEvents(
            in: [calendar],
            maxUniqueEvents: Self.maxScanRows
        )

        if collection.truncated {
            throw NativeError(
                code: ErrorCode.providerUnavailable,
                message: "owned event query exceeded scan limit"
            )
        }

        let requested = requestedOpaqueIds.map(Set.init)
        var found = [String: EKEvent]()

        for event in collection.events {
            guard event.calendar?.calendarIdentifier
                    == calendar.calendarIdentifier,
                  let opaqueId = Self.opaqueId(from: event) else {
                continue
            }

            if let requested, !requested.contains(opaqueId) {
                continue
            }

            if found[opaqueId] != nil {
                throw NativeError(
                    code: ErrorCode.ownershipConflict,
                    message: "duplicate owned events for one opaque id"
                )
            }

            found[opaqueId] = event
        }

        var result = [[String: Any]]()

        for event in collection.events {
            guard let opaqueId = Self.opaqueId(from: event),
                  let foundEvent = found[opaqueId],
                  foundEvent === event else {
                continue
            }

            let eventId = try stableEventId(for: event)
            rememberOpaqueId(
                opaqueId,
                eventIdentifier: event.eventIdentifier ?? ""
            )

            result.append([
                "opaqueId": opaqueId,
                "eventId": eventId
            ])
        }

        return result
    }

    private func upsertEventBatch(_ rawArguments: Any?) throws
        -> [String: Any] {
        let arguments = try argumentMap(rawArguments)
        let calendarId = try requiredPositiveInt(
            arguments["calendarId"],
            name: "calendarId"
        )
        let targetCalendar = try calendar(
            for: calendarId,
            requireWritable: true
        )

        guard let rawEvents = arguments["events"] as? [Any],
              !rawEvents.isEmpty,
              rawEvents.count <= Self.maxBatchEvents else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid event count"
            )
        }

        var inputs = [EventInput]()
        var seenOpaqueIds = Set<String>()

        for rawEvent in rawEvents {
            guard let map = rawEvent as? [String: Any] else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "invalid event entry"
                )
            }

            let input = try parseEventInput(map)

            guard seenOpaqueIds.insert(input.opaqueId).inserted else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "duplicate opaqueId in batch"
                )
            }

            inputs.append(input)
        }

        let eventStore = eventStoreOnWorker()
        var plans = [UpsertPlan]()

        for input in inputs {
            if let existing = try findOwnedEvent(
                opaqueId: input.opaqueId
            ) {
                guard existing.calendar?.calendarIdentifier
                        == targetCalendar.calendarIdentifier else {
                    throw NativeError(
                        code: ErrorCode.ownershipConflict,
                        message: "owned event exists in another calendar"
                    )
                }

                apply(input, to: existing, calendar: targetCalendar)
                plans.append(
                    UpsertPlan(
                        input: input,
                        event: existing,
                        inserted: false
                    )
                )
            } else {
                let event = EKEvent(eventStore: eventStore)
                apply(input, to: event, calendar: targetCalendar)
                plans.append(
                    UpsertPlan(
                        input: input,
                        event: event,
                        inserted: true
                    )
                )
            }
        }

        var eventIds = [String: Int]()

        do {
            for plan in plans {
                try eventStore.save(
                    plan.event,
                    span: .thisEvent,
                    commit: false
                )

                guard let identifier = plan.event.eventIdentifier,
                      !identifier.isEmpty else {
                    throw NativeError(
                        code: ErrorCode.batchFailed,
                        message: "event write returned no identifier"
                    )
                }

                eventIds[plan.input.opaqueId] = try stableEventId(
                    for: plan.event
                )
            }

            try eventStore.commit()
        } catch let error as NativeError {
            eventStore.reset()
            throw error
        } catch {
            eventStore.reset()
            throw NativeError(
                code: ErrorCode.batchFailed,
                message: "calendar event batch failed"
            )
        }

        for plan in plans {
            if let identifier = plan.event.eventIdentifier {
                rememberOpaqueId(
                    plan.input.opaqueId,
                    eventIdentifier: identifier
                )
            }
        }

        let insertedCount = plans.filter(\.inserted).count
        let updatedCount = plans.count - insertedCount

        return [
            "insertedCount": insertedCount,
            "updatedCount": updatedCount,
            "eventIds": eventIds
        ]
    }

    private func deleteOwnedEventsByIds(_ rawArguments: Any?) throws
        -> [String: Any] {
        let arguments = try argumentMap(rawArguments)
        let calendarId = try requiredPositiveInt(
            arguments["calendarId"],
            name: "calendarId"
        )
        let targetCalendar = try calendar(
            for: calendarId,
            requireWritable: true
        )

        guard let rawEvents = arguments["events"],
              let eventList = rawEvents as? [Any],
              !eventList.isEmpty,
              eventList.count <= Self.maxBatchEvents else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid event count"
            )
        }

        var seenOpaqueIds = Set<String>()
        var seenEventIds = Set<Int>()
        var pending = [(id: Int, identifier: String, event: EKEvent)]()
        var notDeleted = [Int]()

        let eventStore = eventStoreOnWorker()
        let idToIdentifier = loadStringMap(
            key: Self.eventIdToIdentifierKey
        )

        for rawEvent in eventList {
            guard let map = rawEvent as? [String: Any],
                  let rawOpaqueId = map["opaqueId"] as? String,
                  let opaqueId = validOpaqueId(
                    rawOpaqueId.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                  ) else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "invalid opaqueId"
                )
            }

            let eventId = try requiredPositiveInt(
                map["eventId"],
                name: "eventId"
            )

            guard seenOpaqueIds.insert(opaqueId).inserted,
                  seenEventIds.insert(eventId).inserted else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "duplicate delete item"
                )
            }

            guard let identifier = idToIdentifier[String(eventId)],
                  let event = eventStore.event(
                    withIdentifier: identifier
                  ),
                  event.calendar?.calendarIdentifier
                    == targetCalendar.calendarIdentifier,
                  Self.opaqueId(from: event) == opaqueId else {
                notDeleted.append(eventId)
                continue
            }

            pending.append((eventId, identifier, event))
        }

        guard !pending.isEmpty else {
            return [
                "deletedIds": [],
                "notDeletedIds": notDeleted
            ]
        }

        do {
            for item in pending {
                try eventStore.remove(
                    item.event,
                    span: .thisEvent,
                    commit: false
                )
            }

            try eventStore.commit()
        } catch {
            eventStore.reset()
            throw NativeError(
                code: ErrorCode.batchFailed,
                message: "calendar event delete batch failed"
            )
        }

        var deletedIds = [Int]()

        for item in pending {
            deletedIds.append(item.id)
            removeEventMapping(
                eventId: item.id,
                eventIdentifier: item.identifier
            )
        }

        return [
            "deletedIds": deletedIds,
            "notDeletedIds": notDeleted
        ]
    }

    private func muteLegacyOwnedReminders() throws -> Bool {
        let eventStore = eventStoreOnWorker()
        let collection = collectEvents(
            in: eventStore.calendars(for: .event),
            maxUniqueEvents: Self.maxScanRows
        )

        if collection.truncated {
            throw NativeError(
                code: ErrorCode.providerUnavailable,
                message: "owned reminder scan exceeded scan limit"
            )
        }

        let ownedEvents = collection.events.filter {
            Self.opaqueId(from: $0) != nil
        }

        guard ownedEvents.allSatisfy({
            $0.calendar?.allowsContentModifications == true
        }) else {
            return false
        }

        guard !ownedEvents.isEmpty else {
            return true
        }

        do {
            for event in ownedEvents {
                event.alarms = []
                try eventStore.save(
                    event,
                    span: .thisEvent,
                    commit: false
                )
            }

            try eventStore.commit()
            return true
        } catch {
            eventStore.reset()
            throw NativeError(
                code: ErrorCode.batchFailed,
                message: "legacy reminder update failed"
            )
        }
    }

    private func findOwnedEvent(opaqueId: String) throws -> EKEvent? {
        let eventStore = eventStoreOnWorker()

        var opaqueMap = loadStringMap(
            key: Self.opaqueIdToIdentifierKey
        )

        if let identifier = opaqueMap[opaqueId],
           let event = eventStore.event(withIdentifier: identifier) {
            if Self.opaqueId(from: event) == opaqueId {
                return event
            }

            opaqueMap.removeValue(forKey: opaqueId)
            saveStringMap(
                opaqueMap,
                key: Self.opaqueIdToIdentifierKey
            )
        }

        let collection = collectEvents(
            in: eventStore.calendars(for: .event),
            maxUniqueEvents: Self.maxScanRows
        )

        if collection.truncated {
            throw NativeError(
                code: ErrorCode.providerUnavailable,
                message: "owned event lookup exceeded scan limit"
            )
        }

        let matches = collection.events.filter {
            Self.opaqueId(from: $0) == opaqueId
        }

        if matches.count > 1 {
            throw NativeError(
                code: ErrorCode.ownershipConflict,
                message: "duplicate owned events for one opaque id"
            )
        }

        if let event = matches.first,
           let identifier = event.eventIdentifier {
            rememberOpaqueId(
                opaqueId,
                eventIdentifier: identifier
            )
        }

        return matches.first
    }

    private func apply(
        _ input: EventInput,
        to event: EKEvent,
        calendar: EKCalendar
    ) {
        event.calendar = calendar
        event.title = input.title
        event.location = input.location
        event.startDate = input.startDate
        event.endDate = input.endDate
        event.timeZone = input.timeZone
        event.isAllDay = false
        event.url = URL(
            string: "\(Self.markerPrefix)\(input.opaqueId)"
        )

        if let minutes = input.reminderMinutes {
            event.alarms = [
                EKAlarm(relativeOffset: -Double(minutes * 60))
            ]
        } else {
            event.alarms = []
        }
    }

    private func calendar(
        for id: Int,
        requireWritable: Bool
    ) throws -> EKCalendar {
        guard let identifier = mappedCalendarIdentifier(for: id),
              let calendar = eventStoreOnWorker().calendar(
                withIdentifier: identifier
              ) else {
            throw NativeError(
                code: ErrorCode.calendarUnavailable,
                message: "calendar identifier unavailable"
            )
        }

        if requireWritable && !calendar.allowsContentModifications {
            throw NativeError(
                code: ErrorCode.calendarUnavailable,
                message: "calendar is not writable"
            )
        }

        return calendar
    }

    private func collectEvents(
        in calendars: [EKCalendar],
        maxUniqueEvents: Int
    ) -> EventCollection {
        guard !calendars.isEmpty else {
            return EventCollection(events: [], truncated: false)
        }

        let eventStore = eventStoreOnWorker()
        var events = [EKEvent]()
        var seenKeys = Set<String>()

        for window in scanWindows() {
            let predicate = eventStore.predicateForEvents(
                withStart: window.start,
                end: window.end,
                calendars: calendars
            )

            for event in eventStore.events(matching: predicate) {
                let key = eventKey(event)

                guard seenKeys.insert(key).inserted else {
                    continue
                }

                if events.count >= maxUniqueEvents {
                    return EventCollection(
                        events: events,
                        truncated: true
                    )
                }

                events.append(event)
            }
        }

        return EventCollection(events: events, truncated: false)
    }

    private func scanWindows() -> [(start: Date, end: Date)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        guard let start = calendar.date(
            from: DateComponents(year: 1900, month: 1, day: 1)
        ),
        let finalEnd = calendar.date(
            from: DateComponents(year: 2201, month: 1, day: 1)
        ) else {
            return []
        }

        var result = [(start: Date, end: Date)]()
        var cursor = start

        while cursor < finalEnd {
            guard let candidate = calendar.date(
                byAdding: .year,
                value: 3,
                to: cursor
            ) else {
                break
            }

            let end = min(candidate, finalEnd)
            result.append((start: cursor, end: end))

            guard end > cursor else {
                break
            }

            cursor = end
        }

        return result
    }

    private func eventKey(_ event: EKEvent) -> String {
        if let identifier = event.eventIdentifier,
           !identifier.isEmpty {
            return "identifier:\(identifier)"
        }

        let calendarIdentifier =
            event.calendar?.calendarIdentifier ?? ""
        let start = event.startDate?.timeIntervalSinceReferenceDate ?? 0
        let end = event.endDate?.timeIntervalSinceReferenceDate ?? 0
        let title = event.title ?? ""
        let url = event.url?.absoluteString ?? ""

        return "fallback:\(calendarIdentifier)|\(start)|\(end)|\(title)|\(url)"
    }

    private func incompleteEventScan(reason: String) -> [String: Any] {
        [
            "events": [],
            "complete": false,
            "reason": reason
        ]
    }

    private func argumentMap(_ rawArguments: Any?) throws
        -> [String: Any] {
        if rawArguments == nil || rawArguments is NSNull {
            return [:]
        }

        guard let arguments = rawArguments as? [String: Any] else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "arguments must be a map"
            )
        }

        return arguments
    }

    private func requiredPositiveInt(
        _ rawValue: Any?,
        name: String
    ) throws -> Int {
        guard let value = int64(rawValue),
              value > 0,
              value <= Int64(Int.max) else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid \(name)"
            )
        }

        return Int(value)
    }

    private func int64(_ value: Any?) -> Int64? {
        if let value = value as? Int {
            return Int64(value)
        }

        if let value = value as? Int64 {
            return value
        }

        if value is Bool {
            return nil
        }

        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }

        let doubleValue = number.doubleValue
        guard doubleValue.isFinite,
              doubleValue.rounded() == doubleValue,
              doubleValue >= Double(Int64.min),
              doubleValue <= Double(Int64.max) else {
            return nil
        }

        return number.int64Value
    }

    private func parseOpaqueIds(_ rawValue: Any?) throws -> [String]? {
        guard rawValue != nil, !(rawValue is NSNull) else {
            return nil
        }

        guard let values = rawValue as? [Any],
              values.count <= Self.maxQueryOpaqueIds else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid opaqueIds"
            )
        }

        var result = [String]()
        var seen = Set<String>()

        for value in values {
            guard let raw = value as? String,
                  let opaqueId = validOpaqueId(
                    raw.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                  ),
                  seen.insert(opaqueId).inserted else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "invalid opaqueIds"
                )
            }

            result.append(opaqueId)
        }

        return result
    }

    private func parseEventInput(
        _ raw: [String: Any]
    ) throws -> EventInput {
        guard let rawOpaqueId = raw["opaqueId"] as? String,
              let opaqueId = validOpaqueId(
                rawOpaqueId.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
              ) else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid opaqueId"
            )
        }

        let title = (raw["title"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty,
              title.utf16.count <= Self.maxTitleLength else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid title"
            )
        }

        let location = (raw["location"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard location.utf16.count <= Self.maxLocationLength else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid location"
            )
        }

        guard let startMillis = int64(raw["startMillis"]),
              let endMillis = int64(raw["endMillis"]),
              startMillis > 0,
              endMillis > startMillis else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid event interval"
            )
        }

        guard let rawTimeZone = raw["timeZone"] as? String else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid timeZone"
            )
        }

        let timeZoneIdentifier = rawTimeZone
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !timeZoneIdentifier.isEmpty,
              timeZoneIdentifier.utf16.count
                <= Self.maxTimeZoneLength,
              let timeZone = TimeZone(
                identifier: timeZoneIdentifier
              ),
              timeZone.identifier == "GMT"
                ? timeZoneIdentifier == "GMT"
                    || timeZoneIdentifier == "UTC"
                : true else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid timeZone"
            )
        }

        guard raw.keys.contains("reminderMinutes") else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "reminderMinutes is required"
            )
        }

        let reminderMinutes: Int?

        if raw["reminderMinutes"] == nil
            || raw["reminderMinutes"] is NSNull {
            reminderMinutes = nil
        } else {
            let value = try requiredPositiveOrZeroInt(
                raw["reminderMinutes"],
                name: "reminderMinutes"
            )

            guard value <= Self.maxReminderMinutes else {
                throw NativeError(
                    code: ErrorCode.invalidArgs,
                    message: "invalid reminderMinutes"
                )
            }

            reminderMinutes = value
        }

        return EventInput(
            opaqueId: opaqueId,
            title: title,
            location: location,
            startDate: Date(
                timeIntervalSince1970: Double(startMillis) / 1_000
            ),
            endDate: Date(
                timeIntervalSince1970: Double(endMillis) / 1_000
            ),
            reminderMinutes: reminderMinutes,
            timeZone: timeZone
        )
    }

    private func requiredPositiveOrZeroInt(
        _ rawValue: Any?,
        name: String
    ) throws -> Int {
        guard let value = int64(rawValue),
              value >= 0,
              value <= Int64(Int.max) else {
            throw NativeError(
                code: ErrorCode.invalidArgs,
                message: "invalid \(name)"
            )
        }

        return Int(value)
    }

    private func validOpaqueId(_ value: String) -> String? {
        let uuidPattern =
            "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
            + "[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"

        let hexPattern = "^[0-9a-fA-F]{16,64}$"

        guard value.range(
            of: uuidPattern,
            options: .regularExpression
        ) != nil
        || value.range(
            of: hexPattern,
            options: .regularExpression
        ) != nil else {
            return nil
        }

        return value
    }

    private func isPotentialMarker(_ event: EKEvent) -> Bool {
        event.url?.absoluteString.hasPrefix(Self.markerPrefix) == true
    }

    private static func opaqueId(from event: EKEvent) -> String? {
        guard let url = event.url else {
            return nil
        }

        let raw = url.absoluteString
        guard raw.hasPrefix(markerPrefix) else {
            return nil
        }

        let opaqueId = String(raw.dropFirst(markerPrefix.count))
        let uuidPattern =
            "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
            + "[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
        let hexPattern = "^[0-9a-fA-F]{16,64}$"

        guard opaqueId.range(
            of: uuidPattern,
            options: .regularExpression
        ) != nil
        || opaqueId.range(
            of: hexPattern,
            options: .regularExpression
        ) != nil else {
            return nil
        }

        guard raw == "\(markerPrefix)\(opaqueId)",
              url.scheme == "jxucampushub",
              url.host == "calendar-event",
              url.path == "/\(opaqueId)",
              url.query == nil,
              url.fragment == nil,
              url.user == nil,
              url.password == nil,
              url.port == nil else {
            return nil
        }

        return opaqueId
    }

    private func stableCalendarId(for calendar: EKCalendar) throws -> Int {
        try stableIntegerId(
            identifier: calendar.calendarIdentifier,
            forwardKey: Self.calendarIdentifierToIdKey,
            reverseKey: Self.calendarIdToIdentifierKey,
            nextKey: Self.nextCalendarIdKey
        )
    }

    private func stableEventId(for event: EKEvent) throws -> Int {
        guard let identifier = event.eventIdentifier,
              !identifier.isEmpty else {
            throw NativeError(
                code: ErrorCode.providerUnavailable,
                message: "event identifier unavailable"
            )
        }

        return try stableIntegerId(
            identifier: identifier,
            forwardKey: Self.eventIdentifierToIdKey,
            reverseKey: Self.eventIdToIdentifierKey,
            nextKey: Self.nextEventIdKey
        )
    }

    private func stableIntegerId(
        identifier: String,
        forwardKey: String,
        reverseKey: String,
        nextKey: String
    ) throws -> Int {
        var forward = loadStringMap(key: forwardKey)
        var reverse = loadStringMap(key: reverseKey)

        if let rawId = forward[identifier],
           let id = Int(rawId),
           id > 0,
           reverse[String(id)] == identifier {
            return id
        }

        var nextId = defaults.integer(forKey: nextKey)
        if nextId <= 0 {
            nextId = 1
        }

        while reverse[String(nextId)] != nil {
            guard nextId < Int.max else {
                throw NativeError(
                    code: ErrorCode.providerUnavailable,
                    message: "stable identifier space exhausted"
                )
            }
            nextId += 1
        }

        guard nextId < Int.max else {
            throw NativeError(
                code: ErrorCode.providerUnavailable,
                message: "stable identifier space exhausted"
            )
        }

        forward[identifier] = String(nextId)
        reverse[String(nextId)] = identifier

        saveStringMap(forward, key: forwardKey)
        saveStringMap(reverse, key: reverseKey)
        defaults.set(nextId + 1, forKey: nextKey)

        return nextId
    }

    private func mappedCalendarIdentifier(for id: Int) -> String? {
        loadStringMap(key: Self.calendarIdToIdentifierKey)[String(id)]
    }

    private func rememberOpaqueId(
        _ opaqueId: String,
        eventIdentifier: String
    ) {
        guard !eventIdentifier.isEmpty else {
            return
        }

        var map = loadStringMap(
            key: Self.opaqueIdToIdentifierKey
        )
        map[opaqueId] = eventIdentifier
        saveStringMap(
            map,
            key: Self.opaqueIdToIdentifierKey
        )
    }

    private func removeEventMapping(
        eventId: Int,
        eventIdentifier: String
    ) {
        var idToIdentifier = loadStringMap(
            key: Self.eventIdToIdentifierKey
        )
        var identifierToId = loadStringMap(
            key: Self.eventIdentifierToIdKey
        )

        if idToIdentifier[String(eventId)] == eventIdentifier {
            idToIdentifier.removeValue(forKey: String(eventId))
        }

        if identifierToId[eventIdentifier] == String(eventId) {
            identifierToId.removeValue(forKey: eventIdentifier)
        }

        saveStringMap(
            idToIdentifier,
            key: Self.eventIdToIdentifierKey
        )
        saveStringMap(
            identifierToId,
            key: Self.eventIdentifierToIdKey
        )

        var opaqueMap = loadStringMap(
            key: Self.opaqueIdToIdentifierKey
        )

        for key in opaqueMap.keys where opaqueMap[key] == eventIdentifier {
            opaqueMap.removeValue(forKey: key)
        }

        saveStringMap(
            opaqueMap,
            key: Self.opaqueIdToIdentifierKey
        )
    }

    private func loadStringMap(key: String) -> [String: String] {
        guard let raw = defaults.dictionary(forKey: key) else {
            return [:]
        }

        var result = [String: String]()

        for (key, value) in raw {
            if let value = value as? String {
                result[key] = value
            }
        }

        return result
    }

    private func saveStringMap(
        _ map: [String: String],
        key: String
    ) {
        defaults.set(map, forKey: key)
    }
}
