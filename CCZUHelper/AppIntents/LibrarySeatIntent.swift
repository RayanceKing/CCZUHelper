//
//  LibrarySeatIntent.swift
//  CCZUHelper
//
//  图书馆选座快捷指令：自动登录、查询阅览室/座位、自动识别点选验证码并提交预约，
//  便于用户在「快捷指令」中通过个人自动化定时执行。
//

import AppIntents
import Foundation
import CCZUKit

// MARK: - Intent

/// 预约图书馆座位意图（全程后台执行，自动处理点选验证码）。
struct ReserveLibrarySeatIntent: AppIntent {
    static var title: LocalizedStringResource = "intent.reserve_library_seat.title"
    static var description = IntentDescription("intent.reserve_library_seat.description")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "intent.library.param.room.title",
        description: "intent.library.param.room.description"
    )
    var roomName: String

    @Parameter(
        title: "intent.library.param.seat.title",
        description: "intent.library.param.seat.description"
    )
    var seatNumber: Int?

    @Parameter(
        title: "intent.library.param.date.title",
        description: "intent.library.param.date.description"
    )
    var date: Date?

    @Parameter(
        title: "intent.library.param.start_time.title",
        description: "intent.library.param.start_time.description"
    )
    var startTime: Date?

    @Parameter(
        title: "intent.library.param.end_time.title",
        description: "intent.library.param.end_time.description"
    )
    var endTime: Date?

    @Parameter(
        title: "intent.library.param.prefer_window.title",
        description: "intent.library.param.prefer_window.description",
        default: false
    )
    var preferWindow: Bool

    @Parameter(
        title: "intent.library.param.prefer_power.title",
        description: "intent.library.param.prefer_power.description",
        default: false
    )
    var preferPower: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let calendar = Calendar.current
        let targetDate = calendar.startOfDay(for: date ?? Date())
        let request = LibrarySeatReserveRequest(
            roomName: roomName,
            seatNumber: seatNumber,
            date: targetDate,
            startMinutes: startTime.map { Self.minutes(of: $0, calendar: calendar) },
            endMinutes: endTime.map { Self.minutes(of: $0, calendar: calendar) },
            preferWindow: preferWindow,
            preferPower: preferPower
        )

        let outcome: LibrarySeatReserveOutcome
        do {
            outcome = try await LibrarySeatIntentRunner.reserve(request)
        } catch let error as LibrarySeatIntentError {
            throw error
        } catch let error as CCZUError {
            throw LibrarySeatIntentError.operationFailed(error.errorDescription ?? error.localizedDescription)
        } catch {
            throw LibrarySeatIntentError.operationFailed(error.localizedDescription)
        }

        let format = Bundle.main.localizedString(
            forKey: "intent.library.reserve.success",
            value: nil,
            table: nil
        )
        let text = String(
            format: format,
            outcome.dateText,
            outcome.roomName,
            outcome.seatName,
            outcome.startText,
            outcome.endText
        )
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }

    private static func minutes(of date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}

// MARK: - Request / Outcome

struct LibrarySeatReserveRequest: Sendable {
    let roomName: String
    let seatNumber: Int?
    let date: Date
    let startMinutes: Int?
    let endMinutes: Int?
    let preferWindow: Bool
    let preferPower: Bool
}

struct LibrarySeatReserveOutcome: Sendable {
    let roomName: String
    let seatName: String
    let dateText: String
    let startText: String
    let endText: String
    let captchaAttempts: Int
}

// MARK: - Errors

enum LibrarySeatIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notLoggedIn
    case credentialsMissing
    case invalidDate
    case invalidTime
    case roomNotFound(String)
    case seatUnavailable
    case seatNumberUnavailable(Int)
    case noTimeSlot
    case endTimeUnavailable
    case captchaUnsupported
    case captchaSolveFailed
    case captchaMaxAttempts
    case operationFailed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notLoggedIn:
            return "intent.library.error.not_logged_in"
        case .credentialsMissing:
            return "intent.library.error.credentials_missing"
        case .invalidDate:
            return "intent.library.error.invalid_date"
        case .invalidTime:
            return "intent.library.error.invalid_time"
        case .roomNotFound(let name):
            return dynamic("intent.library.error.room_not_found", arguments: [name])
        case .seatUnavailable:
            return "intent.library.error.seat_unavailable"
        case .seatNumberUnavailable(let number):
            return dynamic("intent.library.error.seat_number_unavailable", arguments: [String(number)])
        case .noTimeSlot:
            return "intent.library.error.no_time_slot"
        case .endTimeUnavailable:
            return "intent.library.error.end_time_unavailable"
        case .captchaUnsupported:
            return "intent.library.error.captcha_unsupported"
        case .captchaSolveFailed:
            return "intent.library.error.captcha_solve_failed"
        case .captchaMaxAttempts:
            return "intent.library.error.captcha_max_attempts"
        case .operationFailed(let message):
            let format = Bundle.main.localizedString(
                forKey: "intent.library.error.failed",
                value: nil,
                table: nil
            )
            return LocalizedStringResource(stringLiteral: String(format: format, message))
        }
    }

    private func dynamic(_ key: String, arguments: [CVarArg]) -> LocalizedStringResource {
        let format = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return LocalizedStringResource(stringLiteral: String(format: format, arguments: arguments))
    }
}

// MARK: - Runner

@MainActor
enum LibrarySeatIntentRunner {
    private static let openingMinutes = 8 * 60
    private static let closingMinutes = 22 * 60
    private static let maxCaptchaAttempts = 3
    private static let fallbackDuration = 120

    static func reserve(_ request: LibrarySeatReserveRequest) async throws -> LibrarySeatReserveOutcome {
        let credentials = try resolveCredentials()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard request.date >= today else { throw LibrarySeatIntentError.invalidDate }

        let app = LibrarySeatApplication(
            username: credentials.username,
            password: credentials.password,
            requestSigner: LibrarySeatSigner.forSDK
        )
        let user = try await app.login()
        guard !user.username.isEmpty else { throw LibrarySeatIntentError.notLoggedIn }

        let room = try await resolveRoom(request.roomName, library: app)
        let dateString = LibrarySeatDateFormatter.string(from: request.date)
        let isToday = calendar.isDate(request.date, inSameDayAs: Date())
        let start = try resolveStart(request.startMinutes, isToday: isToday, now: Date(), calendar: calendar)

        // 先按目标时段（未指定结束时间时按 2 小时）查找可用座位。
        let searchEnd: Int
        if let requestedEnd = request.endMinutes {
            guard requestedEnd > start else { throw LibrarySeatIntentError.invalidTime }
            guard requestedEnd <= closingMinutes else { throw LibrarySeatIntentError.invalidTime }
            searchEnd = requestedEnd
        } else {
            let fallbackEnd = min(start + fallbackDuration, closingMinutes)
            guard fallbackEnd > start else { throw LibrarySeatIntentError.noTimeSlot }
            searchEnd = fallbackEnd
        }

        let seats = try await app.searchSeats(
            roomId: room.id,
            date: dateString,
            begin: start,
            end: searchEnd
        )
        let seat = try selectSeat(from: seats, request: request)

        let end = try await resolveEnd(
            library: app,
            seat: seat,
            date: dateString,
            start: start,
            requestedEnd: request.endMinutes
        )

        let (authID, attempts) = try await verifyCaptcha(library: app)
        _ = try await app.reserveSeat(
            seatId: seat.id,
            date: dateString,
            startTime: start,
            endTime: end,
            authId: authID
        )

        // 同步预约缓存与本地提醒，行为与 App 内预约一致。
        if let reservations = try? await app.getReservations() {
            NotificationHelper.cacheLibrarySeatReservations(reservations)
            await NotificationHelper.scheduleLibrarySeatNotifications(
                reservations: reservations,
                settings: AppSettings()
            )
        }

        return LibrarySeatReserveOutcome(
            roomName: room.name,
            seatName: seat.name,
            dateText: dateString,
            startText: Self.timeText(start),
            endText: Self.timeText(end),
            captchaAttempts: attempts
        )
    }

    private static func resolveCredentials() throws -> (username: String, password: String) {
        let defaults = UserDefaults.standard
        let seatUsername = defaults.string(forKey: "library.seat.username")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if seatUsername.isEmpty {
            throw LibrarySeatIntentError.notLoggedIn
        }
        guard let password = KeychainHelper.read(
            service: KeychainServices.librarySeatKeychain,
            account: seatUsername
        ), !password.isEmpty else {
            throw LibrarySeatIntentError.credentialsMissing
        }
        return (seatUsername, password)
    }

    private static func resolveRoom(_ query: String, library: LibrarySeatApplication) async throws -> LibraryRoom {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw LibrarySeatIntentError.roomNotFound(query) }
        let rooms = try await library.getRooms()
        let normalizedKeyword = Self.normalized(keyword)

        if let exact = rooms.first(where: { Self.normalized($0.name) == normalizedKeyword }) {
            return exact
        }
        let matches = rooms.filter { room in
            let name = Self.normalized(room.name)
            return name.contains(normalizedKeyword) || normalizedKeyword.contains(name)
        }
        guard let matched = matches.max(by: { $0.name.count < $1.name.count }) else {
            throw LibrarySeatIntentError.roomNotFound(query)
        }
        return matched
    }

    private static func selectSeat(
        from seats: [LibrarySeat],
        request: LibrarySeatReserveRequest
    ) throws -> LibrarySeat {
        let available = seats.filter { $0.enabled && $0.status.uppercased() == "FREE" }

        if let seatNumber = request.seatNumber {
            guard let seat = available.first(where: { Self.lastNumber(in: $0.name) == seatNumber }) else {
                throw LibrarySeatIntentError.seatNumberUnavailable(seatNumber)
            }
            return seat
        }

        var candidates = available
        if request.preferWindow {
            let filtered = candidates.filter { $0.window }
            if !filtered.isEmpty { candidates = filtered }
        }
        if request.preferPower {
            let filtered = candidates.filter { $0.power }
            if !filtered.isEmpty { candidates = filtered }
        }
        guard let seat = candidates.first else { throw LibrarySeatIntentError.seatUnavailable }
        return seat
    }

    private static func resolveStart(
        _ requested: Int?,
        isToday: Bool,
        now: Date,
        calendar: Calendar
    ) throws -> Int {
        if let requested {
            guard requested >= openingMinutes, requested < closingMinutes else {
                throw LibrarySeatIntentError.invalidTime
            }
            return requested
        }
        if isToday {
            let nowMinutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
            let roundedUp = ((nowMinutes + 1 + 4) / 5) * 5
            let start = max(openingMinutes, roundedUp)
            guard start < closingMinutes else { throw LibrarySeatIntentError.noTimeSlot }
            return start
        }
        return openingMinutes
    }

    private static func resolveEnd(
        library: LibrarySeatApplication,
        seat: LibrarySeat,
        date: String,
        start: Int,
        requestedEnd: Int?
    ) async throws -> Int {
        let times = try await library.getEndTimes(seatId: seat.id, date: date, start: start)
            .map(\.id)
            .filter { $0 > start }
        if let requestedEnd {
            guard requestedEnd > start else { throw LibrarySeatIntentError.invalidTime }
            if !times.isEmpty, !times.contains(requestedEnd) {
                throw LibrarySeatIntentError.endTimeUnavailable
            }
            return requestedEnd
        }
        guard let latest = times.max() else { throw LibrarySeatIntentError.noTimeSlot }
        return latest
    }

    private static func verifyCaptcha(library: LibrarySeatApplication) async throws -> (authID: String, attempts: Int) {
        var sawSolveFailure = false
        for attempt in 1...maxCaptchaAttempts {
            let challenge = try await library.getCaptchaChallenge()
            guard challenge.wordCheckCount == 1 else {
                throw LibrarySeatIntentError.captchaUnsupported
            }
            guard let points = await captchaPoints(for: challenge) else {
                sawSolveFailure = true
                continue
            }
            do {
                let authID = try await library.verifyCaptcha(challenge: challenge, points: points)
                return (authID, attempt)
            } catch CCZUError.captchaInvalid {
                continue
            }
        }
        if sawSolveFailure {
            throw LibrarySeatIntentError.captchaSolveFailed
        }
        throw LibrarySeatIntentError.captchaMaxAttempts
    }

    /// 使用本地模型识别点选验证码，并换算为与前端一致的 CSS 330px 坐标系。
    private static func captchaPoints(for challenge: LibraryCaptchaChallenge) async -> [LibraryCaptchaPoint]? {
        guard let suggestion = await LibraryCaptchaSolver.shared.suggest(
            imageData: challenge.imageData,
            wordImageData: challenge.wordImageData,
            count: challenge.wordCheckCount
        ) else { return nil }

        let size = LibrarySeatImage.size(of: challenge.imageData)
        guard size.width > 0, size.height > 0 else { return nil }
        let canvasWidth: CGFloat = 330
        let canvasHeight = canvasWidth * size.height / size.width
        let x = Int((suggestion.normalizedPoint.x * canvasWidth).rounded())
        let y = Int((suggestion.normalizedPoint.y * canvasHeight).rounded())
        guard x >= 0, x <= Int(canvasWidth), y >= 0, y <= Int(canvasHeight) else { return nil }
        return [LibraryCaptchaPoint(x: x, y: y)]
    }

    // MARK: - Helpers

    private static func normalized(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        return String(String.UnicodeScalarView(scalars)).lowercased()
    }

    private static func lastNumber(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"\d+"#),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else {
            return nil
        }
        return Int((text as NSString).substring(with: match.range))
    }

    private static func timeText(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
