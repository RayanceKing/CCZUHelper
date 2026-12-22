//
//  LibrarySeatUIHelpers.swift
//  CCZUHelper
//
//  图书馆选座的 App 侧 UI 辅助层（本地化错误 + 平台图片转换）。
//  网络、签名、验证码挑战等逻辑已下沉到 CCZUKit。
//

import Foundation
import SwiftUI

/// 选座流程中 App 侧的表单/校验错误（文案走本地化）。
enum LibrarySeatFeatureError: LocalizedError {
    case credentialsMissing
    case captchaInvalid
    case timeRangeInvalid
    case roomNotFound
    case seatUnavailable
    case noTimeSlot

    var errorDescription: String? {
        switch self {
        case .credentialsMissing: return "library.seat.error.credentials".localized
        case .captchaInvalid: return "library.seat.captcha.invalid".localized
        case .timeRangeInvalid: return "library.seat.error.time_range".localized
        case .roomNotFound: return "library.seat.error.room_not_found".localized
        case .seatUnavailable: return "library.seat.error.seat_unavailable".localized
        case .noTimeSlot: return "library.seat.error.no_time_slot".localized
        }
    }
}

/// 平台图片转换（验证码图片展示用）。
enum LibrarySeatImage {
    static func image(from data: Data) -> Image? {
        guard !data.isEmpty else { return nil }
        #if canImport(UIKit)
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #elseif canImport(AppKit)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #else
        return nil
        #endif
    }

    static func size(of data: Data) -> CGSize {
        guard !data.isEmpty else { return .zero }
        #if canImport(UIKit)
        return UIImage(data: data)?.size ?? .zero
        #elseif canImport(AppKit)
        return NSImage(data: data)?.size ?? .zero
        #else
        return .zero
        #endif
    }
}
