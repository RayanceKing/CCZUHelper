//
//  LibrarySeatProfile.swift
//  CCZUHelper
//
//  图书馆座位系统的多账号资料管理：账号列表持久化、显示名缓存与头像配色。
//

import Foundation
import SwiftUI

/// 一个已保存的座位系统账号资料。
struct LibrarySeatProfile: Codable, Identifiable, Equatable, Sendable {
    var username: String
    var displayName: String

    var id: String { username }

    /// 头像展示的姓氏/首字符：优先取姓名首字，没有姓名时退化为账号首字符。
    var surname: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = name.isEmpty ? username : name
        return source.first.map(String.init) ?? "?"
    }

    /// 根据账号稳定计算配色，保证跨启动颜色不跳变。
    var colorIndex: Int {
        var value = 0
        for scalar in username.unicodeScalars {
            value = (value &* 31 &+ Int(scalar.value)) % 9973
        }
        return abs(value) % LibrarySeatProfile.avatarGradients.count
    }

    var avatarGradient: LinearGradient {
        let colors = LibrarySeatProfile.avatarGradients[colorIndex]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let avatarGradients: [[Color]] = [
        [Color(red: 0.47, green: 0.76, blue: 0.98), Color(red: 0.32, green: 0.62, blue: 0.95)],
        [Color(red: 0.97, green: 0.65, blue: 0.72), Color(red: 0.93, green: 0.47, blue: 0.58)],
        [Color(red: 0.44, green: 0.82, blue: 0.76), Color(red: 0.28, green: 0.66, blue: 0.62)],
        [Color(red: 0.99, green: 0.76, blue: 0.47), Color(red: 0.95, green: 0.58, blue: 0.29)],
        [Color(red: 0.67, green: 0.58, blue: 0.97), Color(red: 0.51, green: 0.41, blue: 0.90)],
        [Color(red: 0.98, green: 0.62, blue: 0.52), Color(red: 0.92, green: 0.43, blue: 0.36)]
    ]
}

/// 多账号资料的本地持久化（密码仍保存在 Keychain 中）。
enum LibrarySeatProfileStore {
    static let defaultsKey = "library.seat.profiles"

    static func load() -> [LibrarySeatProfile] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let profiles = try? JSONDecoder().decode([LibrarySeatProfile].self, from: data) else {
            return []
        }
        return profiles
    }

    static func save(_ profiles: [LibrarySeatProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    /// 新增或更新账号资料；已有账号的空显示名不会被覆盖。
    @discardableResult
    static func upsert(username: String, displayName: String?) -> [LibrarySeatProfile] {
        var profiles = load()
        let key = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return profiles }
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let index = profiles.firstIndex(where: { $0.username.caseInsensitiveCompare(key) == .orderedSame }) {
            if !trimmedName.isEmpty {
                profiles[index].displayName = trimmedName
            }
        } else {
            profiles.append(LibrarySeatProfile(username: key, displayName: trimmedName))
        }
        save(profiles)
        return profiles
    }

    @discardableResult
    static func remove(username: String) -> [LibrarySeatProfile] {
        var profiles = load()
        profiles.removeAll { $0.username.caseInsensitiveCompare(username) == .orderedSame }
        save(profiles)
        return profiles
    }
}
