//
//  LibrarySeatCache.swift
//  CCZUHelper
//
//  图书馆选座本地快照缓存：进入服务时先恢复上次数据，避免每次重新登录与刷新。
//

import Foundation
import CCZUKit

/// 某个账号最近一次成功拉取的座位系统数据快照。
struct LibrarySeatSnapshot: Codable {
    var username: String
    var displayName: String?
    var buildings: [LibraryBuilding]
    var rooms: [LibraryRoom]
    var reservations: [LibraryReservation]
    var roomStats: [Int: [LibraryRoomStat]]
    var statsDate: String?
    var statsDayOffset: Int
    var updatedAt: Date
}

/// 按账号持久化选座快照（UserDefaults）。密码仍由 Keychain 单独保管。
enum LibrarySeatCacheStore {
    private static let keyPrefix = "library.seat.snapshot.v1."

    private static func key(for username: String) -> String {
        keyPrefix + username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func load(username: String) -> LibrarySeatSnapshot? {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = UserDefaults.standard.data(forKey: key(for: trimmed)) else { return nil }
        return try? JSONDecoder().decode(LibrarySeatSnapshot.self, from: data)
    }

    static func save(_ snapshot: LibrarySeatSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: key(for: snapshot.username))
    }

    static func remove(username: String) {
        UserDefaults.standard.removeObject(forKey: key(for: username))
    }
}
