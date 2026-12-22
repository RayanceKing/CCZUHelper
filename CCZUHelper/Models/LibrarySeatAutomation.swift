//
//  LibrarySeatAutomation.swift
//  CCZUHelper
//
//  图书馆选座自动化：未签到自动取消、定时预约（自动处理点选验证码）与本地通知。
//

import Foundation
import CCZUKit
import UserNotifications

/// 未签到时处理策略。
enum LibrarySeatNoShowPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 默认：不做处理。
    case ignore = "default"
    /// 超时前自动取消预约并通知用户。
    case autoCancel = "autoCancel"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ignore: return "library.seat.no_show.default".localized
        case .autoCancel: return "library.seat.no_show.auto_cancel".localized
        }
    }
}

/// 一条等待处理的「未签到自动取消」任务。
struct LibrarySeatNoShowJob: Codable, Identifiable, Equatable, Sendable {
    let username: String
    let reservationId: Int
    let location: String
    let date: String
    let begin: String
    let deadline: Date

    var id: String { "\(username.lowercased())-\(reservationId)" }
}

/// 定时预约计划：账号当天有进行中的预约时，等它结束/被取消的瞬间自动预约该时段。
struct LibrarySeatTimedPlan: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let username: String
    let seatId: Int
    let seatName: String
    let roomId: Int?
    let roomName: String?
    let date: String
    let startTime: Int
    let endTime: Int
    var triggerAt: Date
    var waitingReservationID: Int?
    let createdAt: Date
}

/// 自动化状态持久化。
enum LibrarySeatAutomationStore {
    static let noShowPolicyKey = "librarySeatNoShowPolicy"
    static let preferredRoomKey = "librarySeatPreferredRoomID"
    private static let jobsKey = "library.seat.automation.noShowJobs"
    private static let plansKey = "library.seat.automation.timedPlans"

    static func noShowPolicy() -> LibrarySeatNoShowPolicy {
        let raw = UserDefaults.standard.string(forKey: noShowPolicyKey) ?? ""
        return LibrarySeatNoShowPolicy(rawValue: raw) ?? .ignore
    }

    // MARK: 未签到任务

    static func allJobs() -> [LibrarySeatNoShowJob] {
        guard let data = UserDefaults.standard.data(forKey: jobsKey),
              let jobs = try? JSONDecoder().decode([LibrarySeatNoShowJob].self, from: data) else {
            return []
        }
        return jobs
    }

    static func jobs(for username: String) -> [LibrarySeatNoShowJob] {
        let key = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return [] }
        return allJobs().filter { $0.username.lowercased() == key }
    }

    static func saveJobs(_ jobs: [LibrarySeatNoShowJob], username: String) {
        let key = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        let others = allJobs().filter { $0.username.lowercased() != key }
        let merged = others + jobs
        if let data = try? JSONEncoder().encode(merged) {
            UserDefaults.standard.set(data, forKey: jobsKey)
        }
    }

    static func removeJob(id: String) {
        let remaining = allJobs().filter { $0.id != id }
        if let data = try? JSONEncoder().encode(remaining) {
            UserDefaults.standard.set(data, forKey: jobsKey)
        }
    }

    // MARK: 定时预约计划

    private static func allPlans() -> [String: LibrarySeatTimedPlan] {
        guard let data = UserDefaults.standard.data(forKey: plansKey),
              let plans = try? JSONDecoder().decode([String: LibrarySeatTimedPlan].self, from: data) else {
            return [:]
        }
        return plans
    }

    private static func saveAllPlans(_ plans: [String: LibrarySeatTimedPlan]) {
        if let data = try? JSONEncoder().encode(plans) {
            UserDefaults.standard.set(data, forKey: plansKey)
        }
    }

    private static func planKey(_ username: String) -> String {
        username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func plan(for username: String) -> LibrarySeatTimedPlan? {
        let key = planKey(username)
        guard !key.isEmpty else { return nil }
        return allPlans()[key]
    }

    static func savePlan(_ plan: LibrarySeatTimedPlan) {
        let key = planKey(plan.username)
        guard !key.isEmpty else { return }
        var plans = allPlans()
        plans[key] = plan
        saveAllPlans(plans)
    }

    static func removePlan(username: String) {
        let key = planKey(username)
        guard !key.isEmpty else { return }
        var plans = allPlans()
        plans.removeValue(forKey: key)
        saveAllPlans(plans)
    }

    /// 退出登录 / 删除账号时清空该账号的全部自动化状态。
    static func removeAll(username: String) {
        saveJobs([], username: username)
        removePlan(username: username)
    }
}

/// 未签到自动取消的结果。
enum LibrarySeatNoShowOutcome: Sendable {
    case cancelled
    case checkedIn
    case alreadyHandled
    case failed
}

/// 定时预约的结果。
enum LibrarySeatTimedReservationResult: Sendable {
    case success(seatName: String)
    case failure(String)
}

/// 选座自动化执行器（网络请求 + 本地验证码识别 + 本地通知）。
@MainActor
enum LibrarySeatAutomation {
    /// 座位系统签到超时时间：预约开始后 15 分钟。
    static let checkInTimeout: TimeInterval = 15 * 60

    // MARK: 时间工具

    static func dateTime(date: String, time: String?) -> Date? {
        guard let time, !time.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(date) \(time)")
    }

    static func minutesText(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    // MARK: 预约状态判断

    static func isActive(_ reservation: LibraryReservation) -> Bool {
        guard let status = reservation.status?.uppercased() else { return true }
        return ["CHECK_IN", "AWAY", "RESERVE", "RESERVED", "WAIT"].contains(status)
    }

    static func isCheckedIn(_ reservation: LibraryReservation) -> Bool {
        let status = reservation.status?.uppercased() ?? ""
        if status == "CHECK_IN" || status == "AWAY" { return true }
        if let actual = reservation.actualBegin, !actual.isEmpty { return true }
        return false
    }

    /// 进行中且尚未签到，属于「未签到时」需要处理的对象。
    static func needsCheckIn(_ reservation: LibraryReservation) -> Bool {
        isActive(reservation) && !isCheckedIn(reservation)
    }

    // MARK: 凭据与通知

    static func credentials(for username: String) -> (username: String, password: String)? {
        let account = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else { return nil }
        let password = KeychainHelper.read(
            service: KeychainServices.librarySeatKeychain,
            account: account
        ) ?? ""
        guard !password.isEmpty else { return nil }
        return (account, password)
    }

    static func requestNotificationAuthorization() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func notify(title: String, body: String, id: String) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    // MARK: 未签到自动取消

    /// 在超时点检查预约：仍未签到则取消并通知用户；已签到/已结束则跳过。
    static func cancelNoShow(_ job: LibrarySeatNoShowJob) async -> LibrarySeatNoShowOutcome {
        guard let credentials = credentials(for: job.username) else { return .failed }
        do {
            let app = LibrarySeatApplication(
                username: credentials.username,
                password: credentials.password,
                requestSigner: LibrarySeatSigner.forSDK
            )
            _ = try await app.login()
            let reservations = try await app.getReservations()
            guard let reservation = reservations.first(where: { $0.id == job.reservationId }) else {
                return .alreadyHandled
            }
            guard isActive(reservation) else { return .alreadyHandled }
            if isCheckedIn(reservation) { return .checkedIn }
            _ = try await app.cancelReservation(id: reservation.id)
            await notify(
                title: "library.seat.automation.no_show.title".localized,
                body: "library.seat.automation.no_show.body".localized(
                    with: reservation.location ?? job.location,
                    reservation.begin ?? job.begin
                ),
                id: "librarySeatNoShow-\(job.id)"
            )
            return .cancelled
        } catch {
            return .failed
        }
    }

    // MARK: 定时预约（自动处理验证码）

    /// 尝试为定时计划自动预约；优先原座位，失败时按房间顺序尝试其它可用座位。
    static func attemptTimedReservation(
        _ plan: LibrarySeatTimedPlan,
        preferredRoomID: Int?
    ) async -> LibrarySeatTimedReservationResult {
        guard let credentials = credentials(for: plan.username) else {
            await notifyFailure(plan)
            return .failure("library.seat.automation.timed.failed.body".localized(with: plan.seatName, plan.date, minutesText(plan.startTime)))
        }
        do {
            let app = LibrarySeatApplication(
                username: credentials.username,
                password: credentials.password,
                requestSigner: LibrarySeatSigner.forSDK
            )
            _ = try await app.login()

            // 1. 优先预约用户选中的原座位。
            if await reserveSeat(
                library: app,
                seatId: plan.seatId,
                seatName: plan.seatName,
                date: plan.date,
                start: plan.startTime,
                end: plan.endTime
            ) {
                await notifySuccess(plan, seatName: plan.seatName)
                return .success(seatName: plan.seatName)
            }

            // 2. 原座位不可用：按「房间」偏好顺序搜索该时段其它空闲座位并依次尝试。
            let rooms = (try? await app.getRooms()) ?? []
            var ordered: [LibraryRoom] = []
            if let preferredRoomID, let room = rooms.first(where: { $0.id == preferredRoomID }) {
                ordered.append(room)
            }
            if let roomId = plan.roomId, let room = rooms.first(where: { $0.id == roomId }),
               !ordered.contains(where: { $0.id == room.id }) {
                ordered.append(room)
            }
            for room in rooms where !ordered.contains(where: { $0.id == room.id }) {
                ordered.append(room)
            }

            for room in ordered.prefix(4) {
                guard let seats = try? await app.searchSeats(
                    roomId: room.id,
                    date: plan.date,
                    begin: plan.startTime,
                    end: plan.endTime
                ) else { continue }
                guard let candidate = pickSeat(from: seats, preferredName: plan.seatName) else { continue }
                if await reserveSeat(
                    library: app,
                    seatId: candidate.id,
                    seatName: candidate.name,
                    date: plan.date,
                    start: plan.startTime,
                    end: plan.endTime
                ) {
                    let name = candidate.roomName.map { "\(candidate.name) · \($0)" } ?? candidate.name
                    await notifySuccess(plan, seatName: name)
                    return .success(seatName: name)
                }
                break
            }

            await notifyFailure(plan)
            return .failure("library.seat.automation.timed.failed.body".localized(with: plan.seatName, plan.date, minutesText(plan.startTime)))
        } catch {
            await notifyFailure(plan)
            return .failure(error.localizedDescription)
        }
    }

    static func pickSeat(from seats: [LibrarySeat], preferredName: String) -> LibrarySeat? {
        let free = seats.filter { $0.enabled && $0.status.uppercased() == "FREE" }
        return free.first(where: { $0.name == preferredName }) ?? free.sorted { $0.name < $1.name }.first
    }

    /// 获取验证码、本地识别点选位置并提交预约；验证码错误时自动换一张重试。
    private static func reserveSeat(
        library: LibrarySeatApplication,
        seatId: Int,
        seatName: String,
        date: String,
        start: Int,
        end: Int
    ) async -> Bool {
        for _ in 0..<3 {
            do {
                let challenge = try await library.getCaptchaChallenge()
                guard challenge.wordCheckCount == 1 else { return false }
                guard let points = await captchaPoints(for: challenge) else { continue }
                let authID = try await library.verifyCaptcha(challenge: challenge, points: points)
                _ = try await library.reserveSeat(
                    seatId: seatId,
                    date: date,
                    startTime: start,
                    endTime: end,
                    authId: authID
                )
                return true
            } catch CCZUError.captchaInvalid {
                continue
            } catch {
                return false
            }
        }
        return false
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

    private static func notifySuccess(_ plan: LibrarySeatTimedPlan, seatName: String) async {
        await notify(
            title: "library.seat.automation.timed.success_title".localized,
            body: "library.seat.automation.timed.success_body".localized(
                with: seatName,
                plan.date,
                minutesText(plan.startTime),
                minutesText(plan.endTime)
            ),
            id: "librarySeatTimedSuccess-\(plan.id)"
        )
    }

    private static func notifyFailure(_ plan: LibrarySeatTimedPlan) async {
        await notify(
            title: "library.seat.automation.timed.failed_title".localized,
            body: "library.seat.automation.timed.failed_body".localized(
                with: plan.seatName,
                plan.date,
                minutesText(plan.startTime)
            ),
            id: "librarySeatTimedFailed-\(plan.id)"
        )
    }
}
