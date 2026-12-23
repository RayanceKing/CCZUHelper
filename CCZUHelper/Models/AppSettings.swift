//
//  AppSettings.swift
//  CCZUHelper
//
//  Created by rayanceking on 2025/11/30.
//

import SwiftUI
#if canImport(CCZUKit)
import CCZUKit
#endif

/// 教务登录方式
enum TeachingLoginMethod: String, CaseIterable, Identifiable, Sendable {
    /// 教务企业微信接口
    case jwqywx
    /// 统一身份认证（SSO），数据经 WebVPN 教务系统读取
    case sso

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jwqywx: return "login.method.jwqywx".localized
        case .sso: return "login.method.sso".localized
        }
    }
}

/// 应用设置模型
@Observable
class AppSettings {
        // MARK: - 服务实例
    #if canImport(CCZUKit)
        var jwqywxApplication: JwqywxApplication?
        private var jwqywxUsername: String?
        var teachingAccountError: String?
        /// 统一身份认证客户端（SSO / WebVPN）
        private var ssoClient: DefaultHTTPClient?
        private var ssoUsername: String?
        private var ssoSessionReady = false
        private var ssoLoginTask: Task<Void, Error>?
    #endif
    /// 当前选择的登录方式
    var teachingLoginMethod: TeachingLoginMethod {
        didSet { UserDefaults.standard.set(teachingLoginMethod.rawValue, forKey: Keys.teachingLoginMethod) }
    }
    // MARK: - 周开始日
    enum WeekStartDay: Int, CaseIterable {
        case monday = 1
        case tuesday = 2
        case wednesday = 3
        case thursday = 4
        case friday = 5
        case saturday = 6
        case sunday = 7
        
        var displayName: String {
            switch self {
            case .monday: return "weekday.monday".localized
            case .tuesday: return "weekday.tuesday".localized
            case .wednesday: return "weekday.wednesday".localized
            case .thursday: return "weekday.thursday".localized
            case .friday: return "weekday.friday".localized
            case .saturday: return "weekday.saturday".localized
            case .sunday: return "weekday.sunday".localized
            }
        }
    }
    
    // MARK: - 时间间隔
    enum TimeInterval: Int, CaseIterable {
        case fifteen = 15
        case thirty = 30
        case sixty = 60
        
        var displayName: String {
            switch rawValue {
            case 15: return "time_interval.15min".localized
            case 30: return "time_interval.30min".localized
            case 60: return "time_interval.60min".localized
            default: return "\(rawValue)分钟"
            }
        }
    }
    
    // MARK: - 通知提醒时间
    enum NotificationTime: Int, CaseIterable {
        case none = 15
        case thirtyMinutes = 30
        case oneHour = 60
        
        var displayName: String {
            switch self {
            case .none: return "settings.notification_time.15min".localized
            case .thirtyMinutes: return "settings.notification_time.30min".localized
            case .oneHour: return "settings.notification_time.1hour".localized
            }
        }
    }
    
    // MARK: - 时间轴显示方式
    enum TimelineDisplayMode: Int, CaseIterable {
        case standardTime = 0
        case classTime = 1
        
        var displayName: String {
            switch self {
            case .standardTime: return "settings.timeline_display_standard".localized
            case .classTime: return "settings.timeline_display_class".localized
            }
        }
        
        var description: String {
            switch self {
            case .standardTime: return "settings.timeline_display_standard_desc".localized
            case .classTime: return "settings.timeline_display_class_desc".localized
            }
        }
    }
    
    // MARK: - 存储键
    private enum Keys {
        static let weekStartDay = "weekStartDay"
        static let calendarStartHour = "calendarStartHour"
        static let calendarEndHour = "calendarEndHour"
        static let showGridLines = "showGridLines"
        static let showTimeRuler = "showTimeRuler"
        static let showCurrentTimeline = "showCurrentTimeline"
        static let showAllDayEvents = "showAllDayEvents"
        static let timeInterval = "timeInterval"
        static let courseBlockOpacity = "courseBlockOpacity"
        static let backgroundImageEnabled = "backgroundImageEnabled"
        static let backgroundImagePath = "backgroundImagePath"
        static let backgroundOpacity = "backgroundOpacity" // 新增
        static let isLoggedIn = "isLoggedIn"
        static let teachingLoginMethod = "teachingLoginMethod"
        static let username = "username"
        static let userDisplayName = "userDisplayName"
        static let teahouseDisplayName = "teahouseDisplayName"
        static let semesterStartDate = "semesterStartDate"
        static let enableCourseNotification = "enableCourseNotification"
        static let skipCourseNotificationOnHolidayRest = "skipCourseNotificationOnHolidayRest"
        static let enableExamNotification = "enableExamNotification"
        static let courseNotificationTime = "courseNotificationTime"
        static let examNotificationTime = "examNotificationTime"
        static let enableLibrarySeatStartReminder = "enableLibrarySeatStartReminder"
        static let enableLibrarySeatEndReminder = "enableLibrarySeatEndReminder"
        static let librarySeatReminderTime = "librarySeatReminderTime"
      static let enableLiveActivity = "enableLiveActivity"
        static let userAvatarPath = "userAvatarPath"
        static let enableCalendarSync = "enableCalendarSync"
        static let timelineDisplayMode = "timelineDisplayMode"
        static let useLiquidGlass = "useLiquidGlass"
        static let hideTeahouseBanners = "hideTeahouseBanners"
        static let enableTeahousePostCardHaptic = "enableTeahousePostCardHaptic"
        static let isPrivilege = "isPrivilege"
        static let hasPurchase = "hasPurchase"
        static let enableICloudDataSync = "enableICloudDataSync"
    }
    
    // MARK: - 属性
    var weekStartDay: WeekStartDay {
        didSet { UserDefaults.standard.set(weekStartDay.rawValue, forKey: Keys.weekStartDay) }
    }
    
    var calendarStartHour: Int {
        didSet { UserDefaults.standard.set(calendarStartHour, forKey: Keys.calendarStartHour) }
    }
    
    var calendarEndHour: Int {
        didSet { UserDefaults.standard.set(calendarEndHour, forKey: Keys.calendarEndHour) }
    }
    
    var showGridLines: Bool {
        didSet { UserDefaults.standard.set(showGridLines, forKey: Keys.showGridLines) }
    }
    
    var showTimeRuler: Bool {
        didSet { UserDefaults.standard.set(showTimeRuler, forKey: Keys.showTimeRuler) }
    }

    var showCurrentTimeline: Bool {
        didSet { UserDefaults.standard.set(showCurrentTimeline, forKey: Keys.showCurrentTimeline) }
    }
    
    var showAllDayEvents: Bool {
        didSet { UserDefaults.standard.set(showAllDayEvents, forKey: Keys.showAllDayEvents) }
    }
    
    var timeInterval: TimeInterval {
        didSet { UserDefaults.standard.set(timeInterval.rawValue, forKey: Keys.timeInterval) }
    }
    
    var courseBlockOpacity: Double {
        didSet { UserDefaults.standard.set(courseBlockOpacity, forKey: Keys.courseBlockOpacity) }
    }
    
    var backgroundImageEnabled: Bool {
        didSet { UserDefaults.standard.set(backgroundImageEnabled, forKey: Keys.backgroundImageEnabled) }
    }
    
    var backgroundImagePath: String? {
        didSet { UserDefaults.standard.set(backgroundImagePath, forKey: Keys.backgroundImagePath) }
    }

    var backgroundOpacity: Double { // 新增属性
        didSet { UserDefaults.standard.set(backgroundOpacity, forKey: Keys.backgroundOpacity) }
    }
    
    var isLoggedIn: Bool {
        didSet { UserDefaults.standard.set(isLoggedIn, forKey: Keys.isLoggedIn) }
    }
    
    var username: String? {
        didSet { UserDefaults.standard.set(username, forKey: Keys.username) }
    }
    
    var userDisplayName: String? {
        didSet { UserDefaults.standard.set(userDisplayName, forKey: Keys.userDisplayName) }
    }

    var teahouseDisplayName: String? {
        didSet { UserDefaults.standard.set(teahouseDisplayName, forKey: Keys.teahouseDisplayName) }
    }
    
    var semesterStartDate: Date {
        didSet { UserDefaults.standard.set(semesterStartDate.timeIntervalSince1970, forKey: Keys.semesterStartDate) }
    }
    
    var enableCourseNotification: Bool {
        didSet { UserDefaults.standard.set(enableCourseNotification, forKey: Keys.enableCourseNotification) }
    }

    var skipCourseNotificationOnHolidayRest: Bool {
        didSet { UserDefaults.standard.set(skipCourseNotificationOnHolidayRest, forKey: Keys.skipCourseNotificationOnHolidayRest) }
    }
    
    var enableExamNotification: Bool {
        didSet { UserDefaults.standard.set(enableExamNotification, forKey: Keys.enableExamNotification) }
    }
    
    var userAvatarPath: String? {
        didSet { UserDefaults.standard.set(userAvatarPath, forKey: Keys.userAvatarPath) }
    }
    
    var enableCalendarSync: Bool {
        didSet { UserDefaults.standard.set(enableCalendarSync, forKey: Keys.enableCalendarSync) }
    }
    
    var courseNotificationTime: NotificationTime {
        didSet { UserDefaults.standard.set(courseNotificationTime.rawValue, forKey: Keys.courseNotificationTime) }
    }
    
    var examNotificationTime: NotificationTime {
        didSet { UserDefaults.standard.set(examNotificationTime.rawValue, forKey: Keys.examNotificationTime) }
    }

    /// 图书馆选座：预约开始前提醒
    var enableLibrarySeatStartReminder: Bool {
        didSet { UserDefaults.standard.set(enableLibrarySeatStartReminder, forKey: Keys.enableLibrarySeatStartReminder) }
    }

    /// 图书馆选座：预约即将结束提醒
    var enableLibrarySeatEndReminder: Bool {
        didSet { UserDefaults.standard.set(enableLibrarySeatEndReminder, forKey: Keys.enableLibrarySeatEndReminder) }
    }

    /// 图书馆选座两种提醒共用的提前时间（15 / 30 / 60 分钟）
    var librarySeatReminderTime: NotificationTime {
        didSet { UserDefaults.standard.set(librarySeatReminderTime.rawValue, forKey: Keys.librarySeatReminderTime) }
    }

      var enableLiveActivity: Bool {
          didSet { UserDefaults.standard.set(enableLiveActivity, forKey: Keys.enableLiveActivity) }
      }
    
    var timelineDisplayMode: TimelineDisplayMode {
        didSet { UserDefaults.standard.set(timelineDisplayMode.rawValue, forKey: Keys.timelineDisplayMode) }
    }
    
    var useLiquidGlass: Bool {
        didSet { UserDefaults.standard.set(useLiquidGlass, forKey: Keys.useLiquidGlass) }
    }
    
    var hideTeahouseBanners: Bool {
        didSet { UserDefaults.standard.set(hideTeahouseBanners, forKey: Keys.hideTeahouseBanners) }
    }

    var enableTeahousePostCardHaptic: Bool {
        didSet { UserDefaults.standard.set(enableTeahousePostCardHaptic, forKey: Keys.enableTeahousePostCardHaptic) }
    }
    
    var isPrivilege: Bool {
        didSet { UserDefaults.standard.set(isPrivilege, forKey: Keys.isPrivilege) }
    }

    var hasPurchase: Bool {
        didSet {
            UserDefaults.standard.set(hasPurchase, forKey: Keys.hasPurchase)
            if !hasPurchase {
                hideTeahouseBanners = false
                enableICloudDataSync = false
                enableLiveActivity = false
            }
        }
    }

    var enableICloudDataSync: Bool {
        didSet { UserDefaults.standard.set(enableICloudDataSync, forKey: Keys.enableICloudDataSync) }
    }
    
    // MARK: - 初始化
    init() {
        let defaults = UserDefaults.standard
        
        // 加载周开始日
        let weekStartDayRaw = defaults.integer(forKey: Keys.weekStartDay)
        self.weekStartDay = WeekStartDay(rawValue: weekStartDayRaw) ?? .monday
        
        // 加载日历时间范围
        self.calendarStartHour = defaults.object(forKey: Keys.calendarStartHour) as? Int ?? 8
        self.calendarEndHour = defaults.object(forKey: Keys.calendarEndHour) as? Int ?? 21
        
        // 加载显示选项
        self.showGridLines = defaults.object(forKey: Keys.showGridLines) as? Bool ?? true
        self.showTimeRuler = defaults.object(forKey: Keys.showTimeRuler) as? Bool ?? true
        self.showCurrentTimeline = defaults.object(forKey: Keys.showCurrentTimeline) as? Bool ?? true
        self.showAllDayEvents = defaults.object(forKey: Keys.showAllDayEvents) as? Bool ?? false
        
        // 加载时间间隔
        let timeIntervalRaw = defaults.integer(forKey: Keys.timeInterval)
        self.timeInterval = TimeInterval(rawValue: timeIntervalRaw) ?? .sixty
        
        // 加载课程块透明度
        self.courseBlockOpacity = defaults.object(forKey: Keys.courseBlockOpacity) as? Double ?? 0.5
        
        // 加载背景图片设置
        self.backgroundImageEnabled = defaults.bool(forKey: Keys.backgroundImageEnabled)
        self.backgroundImagePath = defaults.string(forKey: Keys.backgroundImagePath)
        self.backgroundOpacity = defaults.object(forKey: Keys.backgroundOpacity) as? Double ?? 0.3 // 初始化新增属性
        
        // 加载登录状态
        self.isLoggedIn = defaults.bool(forKey: Keys.isLoggedIn)
        self.teachingLoginMethod = defaults.string(forKey: Keys.teachingLoginMethod)
            .flatMap(TeachingLoginMethod.init(rawValue:)) ?? .jwqywx
        self.username = defaults.string(forKey: Keys.username)
        self.userDisplayName = defaults.string(forKey: Keys.userDisplayName)
        self.teahouseDisplayName = defaults.string(forKey: Keys.teahouseDisplayName)
        
        // 加载学期开始日期（默认为当前日期）
        if let timestamp = defaults.object(forKey: Keys.semesterStartDate) as? Double {
            self.semesterStartDate = Date(timeIntervalSince1970: timestamp)
        } else {
            self.semesterStartDate = Date()
        }
        
        // 加载通知设置
        self.enableCourseNotification = defaults.object(forKey: Keys.enableCourseNotification) as? Bool ?? true
        self.skipCourseNotificationOnHolidayRest = defaults.object(forKey: Keys.skipCourseNotificationOnHolidayRest) as? Bool ?? false
        self.enableExamNotification = defaults.object(forKey: Keys.enableExamNotification) as? Bool ?? true
        
        let courseNotificationTimeRaw = defaults.integer(forKey: Keys.courseNotificationTime)
        self.courseNotificationTime = NotificationTime(rawValue: courseNotificationTimeRaw) ?? .none
        
        let examNotificationTimeRaw = defaults.integer(forKey: Keys.examNotificationTime)
        self.examNotificationTime = NotificationTime(rawValue: examNotificationTimeRaw) ?? .none

        self.enableLibrarySeatStartReminder = defaults.object(forKey: Keys.enableLibrarySeatStartReminder) as? Bool ?? false
        self.enableLibrarySeatEndReminder = defaults.object(forKey: Keys.enableLibrarySeatEndReminder) as? Bool ?? false
        let libraryReminderRaw = defaults.integer(forKey: Keys.librarySeatReminderTime)
        self.librarySeatReminderTime = NotificationTime(rawValue: libraryReminderRaw) ?? .none

          // 加载实时活动设置
          self.enableLiveActivity = defaults.object(forKey: Keys.enableLiveActivity) as? Bool ?? false
        
        // 加载用户头像路径
        self.userAvatarPath = defaults.string(forKey: Keys.userAvatarPath)
        
        // 日历同步开关
        self.enableCalendarSync = defaults.object(forKey: Keys.enableCalendarSync) as? Bool ?? false
        
        // 加载时间轴显示方式
        let timelineDisplayModeRaw = defaults.integer(forKey: Keys.timelineDisplayMode)
        self.timelineDisplayMode = TimelineDisplayMode(rawValue: timelineDisplayModeRaw) ?? .standardTime
        
        if let stored = defaults.object(forKey: Keys.useLiquidGlass) as? Bool {
            self.useLiquidGlass = stored
        } else {
            if #available(iOS 26, macOS 26, *) {
                self.useLiquidGlass = true
            } else {
                self.useLiquidGlass = false
            }
        }
        
        // 加载茶馆横幅隐藏设置
        self.hideTeahouseBanners = defaults.object(forKey: Keys.hideTeahouseBanners) as? Bool ?? false
        self.enableTeahousePostCardHaptic = defaults.object(forKey: Keys.enableTeahousePostCardHaptic) as? Bool ?? true
        
        // 加载用户特权状态
        self.isPrivilege = defaults.object(forKey: Keys.isPrivilege) as? Bool ?? false
        self.hasPurchase = defaults.object(forKey: Keys.hasPurchase) as? Bool ?? false

        // iCloud 数据同步开关（会员可用）
        self.enableICloudDataSync = defaults.object(forKey: Keys.enableICloudDataSync) as? Bool ?? false
        if !self.hasPurchase {
            self.enableICloudDataSync = false
            self.enableLiveActivity = false
        }

#if canImport(CCZUKit)
        // 启动时直接用 Keychain 中的真实凭据恢复客户端，避免空密码占位导致后续请求失败
        if self.isLoggedIn,
           let (username, password) = AccountSyncManager.retrieveAccountFromiCloud(preferredUsername: self.username) {
            let client = DefaultHTTPClient(username: username, password: password)
            self.jwqywxApplication = JwqywxApplication(client: client)
            self.jwqywxUsername = username
            self.ssoClient = DefaultHTTPClient(username: username, password: password)
            self.ssoUsername = username
            self.ssoSessionReady = false
            self.username = username
        }
#endif
    }

#if canImport(CCZUKit)
    /// 配置统一身份认证（SSO / WebVPN）客户端
    private func configureSSOClient(username: String, password: String) {
        ssoLoginTask?.cancel()
        ssoLoginTask = nil
        ssoClient = DefaultHTTPClient(username: username, password: password)
        ssoUsername = username
        ssoSessionReady = false
    }

    /// 在登录后配置教务应用客户端
    func configureJwqywx(username: String, password: String) {
        let client = DefaultHTTPClient(username: username, password: password)
        self.jwqywxApplication = JwqywxApplication(client: client)
        self.jwqywxUsername = username
        if ssoClient == nil || ssoUsername != username {
            configureSSOClient(username: username, password: password)
        }
    }

    /// 切换账号时清理上一个用户的展示信息，避免头像/姓名残留
    private func resetProfileIfAccountChanged(to newUsername: String) {
        guard let current = username, current != newUsername else { return }
        if let avatarPath = userAvatarPath {
            try? FileManager.default.removeItem(atPath: avatarPath)
        }
        userDisplayName = nil
        teahouseDisplayName = nil
        userAvatarPath = nil
    }

    /// Install a manually entered account only after it has successfully authenticated.
    func acceptTeachingLogin(_ app: JwqywxApplication, username: String) {
        resetProfileIfAccountChanged(to: username)
        jwqywxApplication = app
        jwqywxUsername = username
        teachingAccountError = nil
        teachingLoginMethod = .jwqywx
        if ssoUsername != username {
            ssoClient = nil
            ssoUsername = nil
            ssoSessionReady = false
        }
    }

    /// 接受统一身份认证（SSO）登录结果
    func acceptSSOLogin(_ client: DefaultHTTPClient, username: String) {
        resetProfileIfAccountChanged(to: username)
        ssoLoginTask?.cancel()
        ssoLoginTask = nil
        ssoClient = client
        ssoUsername = username
        ssoSessionReady = true
        teachingAccountError = nil
        teachingLoginMethod = .sso
        jwqywxApplication = nil
        jwqywxUsername = nil
    }

    /// 从 Keychain 同步账户并配置共享教务客户端
    /// - 返回: 是否成功从 Keychain 读取并完成配置
    @discardableResult
    func configureFromKeychain() -> Bool {
        guard let (username, password) = AccountSyncManager.retrieveAccountFromiCloud(preferredUsername: username) else { return false }
        resetProfileIfAccountChanged(to: username)
        let client = DefaultHTTPClient(username: username, password: password)
        self.jwqywxApplication = JwqywxApplication(client: client)
        self.jwqywxUsername = username
        self.configureSSOClient(username: username, password: password)
        self.username = username
        self.isLoggedIn = true
        return true
    }

    /// 确保统一身份认证（SSO）会话可用；首次调用时通过 CAS 登录
    func ensureSSOClient() async throws -> DefaultHTTPClient {
        guard isLoggedIn, let username, !username.isEmpty else { throw CCZUError.notLoggedIn }
        if ssoClient == nil || ssoUsername != username {
            guard let password = KeychainHelper.read(service: KeychainServices.iCloudKeychain, account: username)
                ?? KeychainHelper.read(service: KeychainServices.localKeychain, account: username) else {
                throw NetworkError.credentialsMissing
            }
            configureSSOClient(username: username, password: password)
        }
        guard let client = ssoClient else { throw CCZUError.notLoggedIn }
        if ssoSessionReady {
            return client
        }
        if let task = ssoLoginTask {
            try await task.value
        } else {
            let task = Task<Void, Error> {
                _ = try await client.ssoUniversalLogin()
            }
            ssoLoginTask = task
            do {
                try await task.value
            } catch {
                ssoLoginTask = nil
                throw error
            }
            ssoLoginTask = nil
        }
        guard ssoClient === client else { throw CancellationError() }
        ssoSessionReady = true
        try Task.checkCancellation()
        guard isLoggedIn, self.username == username else { throw CancellationError() }
        return client
    }

    /// 经统一身份认证会话执行 WebVPN 数据读取
    func performSSOOperation<T>(
        _ operation: @MainActor (DefaultHTTPClient) async throws -> T
    ) async throws -> T {
        let client = try await ensureSSOClient()
        let account = username
        do {
            let result = try await operation(client)
            try Task.checkCancellation()
            guard isLoggedIn, username == account, ssoClient === client else { throw CancellationError() }
            teachingAccountError = nil
            return result
        } catch {
            if !(error is CancellationError) {
                ssoSessionReady = false
            }
            throw error
        }
    }

    // MARK: - 统一数据读取（按登录方式选择企业微信或 SSO / WebVPN）

    /// 成绩
    func fetchGrades() async throws -> Message<CourseGrade> {
        if teachingLoginMethod == .sso {
            return try await performSSOOperation { client in
                try await client.getWebVPNGrades()
            }
        }
        return try await performJwqywxOperation { app in try await app.getGrades() }
    }

    /// 学分绩点
    func fetchCreditsAndRank() async throws -> Message<StudentPoint> {
        if teachingLoginMethod == .sso {
            return try await performSSOOperation { client in
                try await client.getWebVPCreditsAndRank()
            }
        }
        return try await performJwqywxOperation { app in try await app.getCreditsAndRank() }
    }

    /// 学生基本信息
    func fetchStudentBasicInfo() async throws -> Message<StudentBasicInfo> {
        if teachingLoginMethod == .sso {
            return try await performSSOOperation { client in
                try await client.getWebVPNStudentBasicInfo()
            }
        }
        return try await performJwqywxOperation { app in try await app.getStudentBasicInfo() }
    }

    /// 一卡通余额（仅统一身份认证 SSO 可用）
    func fetchCardBalance() async throws -> Message<CardBalance> {
        try await performSSOOperation { client in
            try await client.getWebVPNCardBalance(baseURL: nil)
        }
    }

    /// 考试安排
    func fetchExamArrangements(
        term: String? = nil,
        examType: String = CCZUConstants.Jwqywx.defaultExamType
    ) async throws -> [ExamArrangement] {
        if teachingLoginMethod == .sso {
            return try await performSSOOperation { client in
                try await client.getWebVPNExamArrangements(term: term, examType: examType)
            }
        }
        return try await performJwqywxOperation { app in
            try await app.getExamArrangements(term: term, examType: examType)
        }
    }

    /// 当前学期课表（解析后的课程列表）
    func fetchParsedSchedule() async throws -> [ParsedCourse] {
        if teachingLoginMethod == .sso {
            do {
                let result = try await performSSOOperation { client in
                    try await client.fetchWebVPNClassSchedule()
                }
                return try Self.ensureParsedCourses(result.parsedCourses)
            } catch {
                if error is CancellationError { throw error }
                // 会话可能已失效或 enlink / 教务会话不同步：强制重新登录后重试一次
                ssoSessionReady = false
                let result = try await performSSOOperation { client in
                    try await client.fetchWebVPNClassSchedule()
                }
                return try Self.ensureParsedCourses(result.parsedCourses)
            }
        }
        let scheduleData = try await performJwqywxOperation { app in
            try await app.getCurrentClassSchedule()
        }
        return CalendarParser.parseWeekMatrix(scheduleData)
    }

    /// 解析结果为空时给出明确错误，避免导入出空课表
    private static func ensureParsedCourses(_ courses: [ParsedCourse]) throws -> [ParsedCourse] {
        guard !courses.isEmpty else {
            throw CCZUError.missingData("课表为空（当前学期可能没有已选课程，或教务会话已失效）")
        }
        return courses
    }

    /// Reuse the current account's session; never silently select a different Keychain account.
    func ensureJwqywxLoggedIn() async throws -> JwqywxApplication {
        guard isLoggedIn, let username, !username.isEmpty else { throw CCZUError.notLoggedIn }
        if jwqywxApplication == nil || jwqywxUsername != username {
            guard let password = KeychainHelper.read(service: KeychainServices.iCloudKeychain, account: username)
                ?? KeychainHelper.read(service: KeychainServices.localKeychain, account: username) else {
                throw NetworkError.credentialsMissing
            }
            configureJwqywx(username: username, password: password)
        }
        guard let app = jwqywxApplication else { throw CCZUError.notLoggedIn }
        try await app.ensureLoggedIn()
        guard isLoggedIn, self.username == username, jwqywxApplication === app else {
            throw CancellationError()
        }
        return app
    }

    /// The SDK recovers individual rejected requests. Replaying a whole operation could
    /// repeat successful selections or evaluations that precede the failed request.
    func performJwqywxOperation<T>(
        _ operation: @MainActor (JwqywxApplication) async throws -> T
    ) async throws -> T {
        let app = try await ensureJwqywxLoggedIn()
        let account = username
        let result = try await operation(app)
        try Task.checkCancellation()
        guard isLoggedIn, username == account, jwqywxApplication === app else { throw CancellationError() }
        teachingAccountError = nil
        return result
    }

#endif
    
    // MARK: - 方法
    func logout() {
        // 删除 Keychain 中的密码（同时删除iCloud和本地）
        if let username = username {
            AccountSyncManager.removeAccountFromiCloud(username: username)
        }
        
        // 删除用户头像文件
        if let avatarPath = userAvatarPath {
            try? FileManager.default.removeItem(atPath: avatarPath)
        }
        
    #if canImport(CCZUKit)
        jwqywxApplication = nil
        jwqywxUsername = nil
        ssoLoginTask?.cancel()
        ssoLoginTask = nil
        ssoClient = nil
        ssoUsername = nil
        ssoSessionReady = false
        teachingAccountError = nil
    #endif
        isLoggedIn = false
        username = nil
        userDisplayName = nil
        teahouseDisplayName = nil
        userAvatarPath = nil
        hideTeahouseBanners = false
    }

    // MARK: - iCloud KVS Sync
    func makeICloudSyncPayload() -> [String: Any] {
        [
            Keys.weekStartDay: weekStartDay.rawValue,
            Keys.calendarStartHour: calendarStartHour,
            Keys.calendarEndHour: calendarEndHour,
            Keys.showGridLines: showGridLines,
            Keys.showTimeRuler: showTimeRuler,
            Keys.showCurrentTimeline: showCurrentTimeline,
            Keys.showAllDayEvents: showAllDayEvents,
            Keys.timeInterval: timeInterval.rawValue,
            Keys.courseBlockOpacity: courseBlockOpacity,
            Keys.backgroundImageEnabled: backgroundImageEnabled,
            Keys.backgroundOpacity: backgroundOpacity,
            Keys.semesterStartDate: semesterStartDate.timeIntervalSince1970,
            Keys.enableCourseNotification: enableCourseNotification,
            Keys.skipCourseNotificationOnHolidayRest: skipCourseNotificationOnHolidayRest,
            Keys.enableExamNotification: enableExamNotification,
            Keys.courseNotificationTime: courseNotificationTime.rawValue,
            Keys.examNotificationTime: examNotificationTime.rawValue,
            Keys.enableLibrarySeatStartReminder: enableLibrarySeatStartReminder,
            Keys.enableLibrarySeatEndReminder: enableLibrarySeatEndReminder,
            Keys.librarySeatReminderTime: librarySeatReminderTime.rawValue,
            Keys.timelineDisplayMode: timelineDisplayMode.rawValue,
            Keys.useLiquidGlass: useLiquidGlass,
            Keys.hideTeahouseBanners: hideTeahouseBanners,
            Keys.enableTeahousePostCardHaptic: enableTeahousePostCardHaptic
        ]
    }

    func applyICloudSyncPayload(_ payload: [String: Any]) {
        if let raw = payload[Keys.weekStartDay] as? Int, let day = WeekStartDay(rawValue: raw) {
            weekStartDay = day
        }
        if let value = payload[Keys.calendarStartHour] as? Int { calendarStartHour = value }
        if let value = payload[Keys.calendarEndHour] as? Int { calendarEndHour = value }
        if let value = payload[Keys.showGridLines] as? Bool { showGridLines = value }
        if let value = payload[Keys.showTimeRuler] as? Bool { showTimeRuler = value }
        if let value = payload[Keys.showCurrentTimeline] as? Bool { showCurrentTimeline = value }
        if let value = payload[Keys.showAllDayEvents] as? Bool { showAllDayEvents = value }
        if let raw = payload[Keys.timeInterval] as? Int, let interval = TimeInterval(rawValue: raw) {
            timeInterval = interval
        }
        if let value = payload[Keys.courseBlockOpacity] as? Double { courseBlockOpacity = value }
        if let value = payload[Keys.backgroundImageEnabled] as? Bool { backgroundImageEnabled = value }
        if let value = payload[Keys.backgroundOpacity] as? Double { backgroundOpacity = value }
        if let ts = payload[Keys.semesterStartDate] as? Double { semesterStartDate = Date(timeIntervalSince1970: ts) }
        if let value = payload[Keys.enableCourseNotification] as? Bool { enableCourseNotification = value }
        if let value = payload[Keys.skipCourseNotificationOnHolidayRest] as? Bool { skipCourseNotificationOnHolidayRest = value }
        if let value = payload[Keys.enableExamNotification] as? Bool { enableExamNotification = value }
        if let raw = payload[Keys.courseNotificationTime] as? Int, let t = NotificationTime(rawValue: raw) {
            courseNotificationTime = t
        }
        if let raw = payload[Keys.examNotificationTime] as? Int, let t = NotificationTime(rawValue: raw) {
            examNotificationTime = t
        }
        if let value = payload[Keys.enableLibrarySeatStartReminder] as? Bool {
            enableLibrarySeatStartReminder = value
        }
        if let value = payload[Keys.enableLibrarySeatEndReminder] as? Bool {
            enableLibrarySeatEndReminder = value
        }
        if let raw = payload[Keys.librarySeatReminderTime] as? Int, let t = NotificationTime(rawValue: raw) {
            librarySeatReminderTime = t
        }
        if let raw = payload[Keys.timelineDisplayMode] as? Int, let mode = TimelineDisplayMode(rawValue: raw) {
            timelineDisplayMode = mode
        }
        if let value = payload[Keys.useLiquidGlass] as? Bool { useLiquidGlass = value }
        if let value = payload[Keys.hideTeahouseBanners] as? Bool { hideTeahouseBanners = value }
        if let value = payload[Keys.enableTeahousePostCardHaptic] as? Bool { enableTeahousePostCardHaptic = value }
    }
    
    // MARK: - 课程时间配置 (统一使用 ClassTimeManager)
    
    /// 将节次转换为开始时间(分钟)
    /// - Parameter timeSlot: 节次 (1-12)
    /// - Returns: 从00:00开始的分钟数
    func timeSlotToMinutes(_ timeSlot: Int) -> Int {
        return ClassTimeManager.shared.timeSlotToMinutes(timeSlot)
    }
    
    /// 获取节次的结束时间(分钟)
    /// - Parameter timeSlot: 节次 (1-12)
    /// - Returns: 从00:00开始的分钟数
    func timeSlotEndMinutes(_ timeSlot: Int) -> Int {
        return ClassTimeManager.shared.timeSlotEndMinutes(timeSlot)
    }
    
    /// 将节次转换为开始小时
    /// - Parameter timeSlot: 节次 (1-12)
    /// - Returns: 对应的开始小时
    func timeSlotToHour(_ timeSlot: Int) -> Int {
        guard let classTime = ClassTimeManager.shared.getClassTime(for: timeSlot) else { return 0 }
        return Int(classTime.startTime.prefix(2)) ?? 0
    }
    
    /// 获取课程时长(以分钟为单位)
    /// - Parameters:
    ///   - startSlot: 开始节次
    ///   - duration: 课程持续的节次数
    /// - Returns: 课程实际时长对应的分钟数
    func courseDurationInMinutes(startSlot: Int, duration: Int) -> Int {
        return ClassTimeManager.shared.courseDurationInMinutes(startSlot: startSlot, duration: duration)
    }
}
