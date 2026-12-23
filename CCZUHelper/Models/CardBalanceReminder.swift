//
//  CardBalanceReminder.swift
//  CCZUHelper
//
//  一卡通余额不足提醒：本地偏好存储、每日一次本地通知与定时检查。
//

import Foundation
import UserNotifications
import CCZUKit


// MARK: - 一卡通余额本地快照缓存

struct CardBalanceSnapshot: Codable {
    let card: CardBalance
    let updatedAt: Date
}

/// 按账号持久化一卡通余额快照：进入页面先展示缓存，再后台静默刷新。
enum CardBalanceCacheStore {
    private static let keyPrefix = "cardBalance.snapshot.v1."

    private static func key(for username: String) -> String {
        keyPrefix + username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func load(username: String?) -> CardBalanceSnapshot? {
        guard let username else { return nil }
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = UserDefaults.standard.data(forKey: key(for: trimmed)) else { return nil }
        return try? JSONDecoder().decode(CardBalanceSnapshot.self, from: data)
    }

    static func save(card: CardBalance, updatedAt: Date = Date(), username: String?) {
        guard let username else { return }
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let snapshot = CardBalanceSnapshot(card: card, updatedAt: updatedAt)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: key(for: trimmed))
    }

    static func remove(username: String?) {
        guard let username else { return }
        UserDefaults.standard.removeObject(forKey: key(for: username))
    }
}

/// 一卡通余额不足提醒配置与通知
enum CardBalanceReminder {
    static let enabledKey = "enableCardBalanceReminder"
    static let thresholdKey = "cardBalanceReminderThreshold"
    static let defaultThreshold: Double = 20
    private static let lastNotificationPrefix = "cardBalanceLastNotification_"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    static var threshold: Double {
        guard UserDefaults.standard.object(forKey: thresholdKey) != nil else {
            return defaultThreshold
        }
        return UserDefaults.standard.double(forKey: thresholdKey)
    }

    /// 余额低于设定额度时发送本地通知，同一账号每天最多提醒一次
    static func checkAndNotify(balance: Double, username: String?) async {
        guard isEnabled else { return }
        let limit = threshold
        guard limit > 0, balance < limit else { return }

        let account = username ?? "default"
        let lastNotifyKey = lastNotificationPrefix + account
        if let last = UserDefaults.standard.object(forKey: lastNotifyKey) as? Date,
           Calendar.current.isDateInToday(last) {
            return
        }

        await NotificationHelper.requestAuthorizationIfNeeded()
        let center = UNUserNotificationCenter.current()
        let authorization = await center.notificationSettings().authorizationStatus
        #if os(iOS) || os(watchOS) || os(visionOS)
        let isAuthorized = authorization == .authorized || authorization == .provisional || authorization == .ephemeral
        #else
        let isAuthorized = authorization == .authorized || authorization == .provisional
        #endif
        guard isAuthorized else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "card_balance.reminder.notification_title".localized
        content.body = "card_balance.reminder.notification_body".localized(with: balance, limit)
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "card_balance_low_\(account)_\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        do {
            try await center.add(request)
            UserDefaults.standard.set(Date(), forKey: lastNotifyKey)
        } catch {
            print("Failed to schedule card balance notification: \(error)")
        }
    }
}

/// 每天中午 12 点检查一次一卡通余额（应用运行期间）
@MainActor
final class CardBalanceReminderMonitor {
    static let shared = CardBalanceReminderMonitor()
    private var task: Task<Void, Never>?

    private init() {}

    func start(with settings: AppSettings) {
        task?.cancel()
        task = Task { [weak settings] in
            while !Task.isCancelled {
                let now = Date()
                let calendar = Calendar.current
                var next = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
                if next <= now {
                    next = calendar.date(byAdding: .day, value: 1, to: next) ?? now
                }
                let interval = max(next.timeIntervalSince(now), 1)
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    return
                }
                guard !Task.isCancelled, let settings else { return }
                guard CardBalanceReminder.isEnabled,
                      settings.isLoggedIn,
                      settings.teachingLoginMethod == .sso else {
                    continue
                }
                do {
                    let response = try await settings.fetchCardBalance()
                    if let card = response.message.first {
                        CardBalanceCacheStore.save(card: card, username: settings.username)
                        await CardBalanceReminder.checkAndNotify(
                            balance: card.balance,
                            username: settings.username
                        )
                    }
                } catch {
                    print("定时查询一卡通余额失败: \(error)")
                }
            }
        }
    }
}
