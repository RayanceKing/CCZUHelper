//
//  LibrarySeatAccountViews.swift
//  CCZUHelper
//
//  图书馆选座多账号头像、账号菜单、添加账号与账户设置界面。
//

import SwiftUI
import CCZUKit
import UserNotifications

/// 圆形姓氏头像。
struct LibrarySeatAvatarView: View {
    let profile: LibrarySeatProfile
    var size: CGFloat = 36

    var body: some View {
        Text(profile.surname)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                Circle().fill(profile.avatarGradient)
            )
            .clipShape(Circle())
    }
}

/// 添加新的座位系统账号，布局与登录页（企业微信认证登录）保持一致。
struct LibrarySeatAddAccountSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onSubmit: @MainActor (_ username: String, _ password: String) async -> String?

    @State private var username = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var canSubmit: Bool {
        !isSubmitting
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image("AppIcon-iOS-Default-128x128")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                        Text("library.seat.account.add_title".localized)
                            .font(.title)
                            .fontWeight(.bold)

                        Text("library.seat.login_hint".localized)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Section {
                    TextField("library.seat.username".localized, text: $username)
                        .textContentType(.username)
                        #if os(iOS) || os(tvOS) || os(visionOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        #if os(iOS)
                        .keyboardType(.asciiCapable)
                        #endif
                        .autocorrectionDisabled()
                        .disabled(isSubmitting)
                        .accessibilityLabel("library.seat.username".localized)

                    SecureField("library.seat.password".localized, text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .disabled(isSubmitting)
                        .accessibilityLabel("library.seat.password".localized)
                        .onSubmit {
                            guard canSubmit else { return }
                            submit()
                        }
                }

                Section {
                    VStack(spacing: 10) {
                        if #available(iOS 26.0, macOS 26.0, *) {
                            Button(action: submit) {
                                loginButtonLabel
                            }
                            .disabled(!canSubmit)
                            #if os(visionOS)
                            .buttonStyle(.borderedProminent)
                            #else
                            .buttonStyle(.glassProminent)
                            #endif
                            .controlSize(.large)
                            .buttonBorderShape(.automatic)
                        } else {
                            Button(action: submit) {
                                loginButtonLabel
                            }
                            .disabled(!canSubmit)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .buttonBorderShape(.automatic)
                        }

                        Text("library.seat.account.add_footer".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle("library.seat.account.add_title".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .safeAreaInset(edge: .top, spacing: 0) {
                if let errorMessage {
                    TeachingErrorBanner(message: errorMessage)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("common.cancel".localized)
                    .disabled(isSubmitting)
                }
            }
        }
    }

    private var loginButtonLabel: some View {
        HStack {
            if isSubmitting {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
            } else {
                Text("library.seat.login".localized)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func submit() {
        guard canSubmit else { return }
        let account = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
        isSubmitting = true
        errorMessage = nil
        Task {
            let error = await onSubmit(account, secret)
            isSubmitting = false
            if let error {
                errorMessage = error
            } else {
                dismiss()
            }
        }
    }
}

/// 「我的」页面：分组卡片式的个人数据、通知设置与账号管理入口。
struct LibrarySeatAccountSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var profiles: [LibrarySeatProfile]
    @Binding var activeUsername: String
    let reservations: [LibraryReservation]
    let onSelect: (LibrarySeatProfile) -> Void
    let onDelete: (LibrarySeatProfile) -> Void
    let onAddAccount: () -> Void
    let onRefresh: @MainActor @Sendable () async -> Void
    let onLogout: () -> Void

    private var upcomingReservations: [LibraryReservation] {
        reservations
            .filter { LibrarySeatView.isActiveReservation($0) }
            .sorted { ($0.onDate, $0.begin ?? "") < ($1.onDate, $1.begin ?? "") }
    }

    private var historyReservations: [LibraryReservation] {
        reservations
            .filter { !LibrarySeatView.isActiveReservation($0) }
            .sorted { ($0.onDate, $0.begin ?? "") > ($1.onDate, $1.begin ?? "") }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LibrarySeatReservationListView(
                            title: "library.seat.account.history".localized,
                            reservations: historyReservations,
                            emptyText: "library.seat.account.no_history".localized
                        )
                    } label: {
                        Text("library.seat.account.history".localized)
                    }

                    NavigationLink {
                        LibrarySeatPreferenceView(
                            reservations: reservations,
                            updatedAt: LibrarySeatCacheStore.load(username: activeUsername)?.updatedAt
                        )
                    } label: {
                        Text("library.seat.account.seat_preferences".localized)
                    }
                }

                Section {
                    NavigationLink {
                        LibrarySeatReminderSettingsView()
                    } label: {
                        Text("library.seat.account.reminders".localized)
                    }

                    NavigationLink {
                        LibrarySeatReservationListView(
                            title: "library.seat.account.upcoming".localized,
                            reservations: upcomingReservations,
                            emptyText: "library.seat.account.no_upcoming".localized
                        )
                    } label: {
                        Text("library.seat.account.upcoming".localized)
                    }

                    NavigationLink {
                        LibrarySeatAccountsManageView(
                            profiles: $profiles,
                            activeUsername: activeUsername,
                            onSelect: onSelect,
                            onDelete: onDelete,
                            onAddAccount: onAddAccount,
                            onRefresh: { await onRefresh() }
                        )
                    } label: {
                        Text("library.seat.account.accounts".localized)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onLogout()
                    } label: {
                        HStack {
                            Spacer()
                            Text("library.seat.logout".localized)
                            Spacer()
                        }
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #else
            .listStyle(.inset)
            #endif
            .navigationTitle("library.seat.profile.settings".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
                        Button(role: .close) {
                            dismiss()
                        }
                        .tint(closeButtonTint)
                    } else {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .tint(closeButtonTint)
                        .accessibilityLabel("common.close".localized)
                    }
                }
            }
        }
    }

    /// 关闭按钮使用随明暗模式变化的中性灰玻璃，避免强调色或高对比纯白/纯黑。
    private var closeButtonTint: Color {
        #if os(iOS)
        Color(uiColor: .systemGray4)
        #elseif os(macOS)
        Color(nsColor: .systemGray)
        #else
        Color.secondary
        #endif
    }

}

/// 座位偏好：按历史预约次数统计常去的座位，并按次数从高到低排列。
struct LibrarySeatPreferenceView: View {
    let reservations: [LibraryReservation]
    let updatedAt: Date?

    private struct PreferenceItem: Identifiable {
        let location: String
        let count: Int
        var id: String { location }
    }

    private var items: [PreferenceItem] {
        var counts: [String: Int] = [:]
        for reservation in reservations {
            let status = reservation.status?.uppercased() ?? ""
            if status == "CANCEL" || status == "CANCELLED" { continue }
            let location = (reservation.location ?? reservation.receipt ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !location.isEmpty else { continue }
            counts[location, default: 0] += 1
        }
        return counts
            .map { PreferenceItem(location: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.location.localizedStandardCompare(rhs.location) == .orderedAscending
            }
    }

    var body: some View {
        List {
            Section {
                if items.isEmpty {
                    Text("library.seat.preference.empty".localized)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Text(item.location)
                                .font(.body)
                            Spacer(minLength: 8)
                            Text("library.seat.preference.count".localized(with: item.count))
                                .font(.body)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                if let updatedAt {
                    Text("library.seat.preference.footer".localized(with: Self.updatedText(updatedAt)))
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle("library.seat.account.seat_preferences".localized)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private static func updatedText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// 历史预约 / 未来日程列表。
struct LibrarySeatReservationListView: View {
    let title: String
    let reservations: [LibraryReservation]
    let emptyText: String

    var body: some View {
        List {
            if reservations.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(reservations, id: \.id) { reservation in
                    LibrarySeatReservationSummaryRow(reservation: reservation)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// 预约摘要行（用于历史预约与未来日程）。
struct LibrarySeatReservationSummaryRow: View {
    let reservation: LibraryReservation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(reservation.location ?? reservation.receipt ?? "—")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(LibrarySeatView.reservationStatusText(reservation.status))
                    .font(.caption)
                    .foregroundStyle(LibrarySeatView.reservationStatusColor(reservation.status))
            }
            Text("\(reservation.onDate) \(reservation.begin ?? "") - \(reservation.end ?? "")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let message = reservation.message, !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 预约与通知设置：开始 / 结束提醒开关与提前提醒时间。
struct LibrarySeatReminderSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        List {
            Section("settings.library_seat_notification".localized) {
                Toggle(isOn: startReminderBinding) {
                    Label("settings.enable_library_seat_start_reminder".localized, systemImage: "calendar")
                }

                Toggle(isOn: endReminderBinding) {
                    Label("settings.enable_library_seat_end_reminder".localized, systemImage: "bell.badge")
                }

                if settings.enableLibrarySeatStartReminder || settings.enableLibrarySeatEndReminder {
                    Picker("settings.notification_time".localized, selection: Binding(
                        get: { settings.librarySeatReminderTime },
                        set: { settings.librarySeatReminderTime = $0 }
                    )) {
                        ForEach(AppSettings.NotificationTime.allCases, id: \.rawValue) { time in
                            Text(time.displayName).tag(time)
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle("library.seat.account.reminders".localized)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: settings.enableLibrarySeatStartReminder) { _, _ in
            rescheduleReminders()
        }
        .onChange(of: settings.enableLibrarySeatEndReminder) { _, _ in
            rescheduleReminders()
        }
        .onChange(of: settings.librarySeatReminderTime) { _, _ in
            rescheduleReminders()
        }
    }

    private var startReminderBinding: Binding<Bool> {
        Binding(
            get: { settings.enableLibrarySeatStartReminder },
            set: { newValue in
                if newValue {
                    Task {
                        let granted = (try? await UNUserNotificationCenter.current()
                            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                        await MainActor.run { settings.enableLibrarySeatStartReminder = granted }
                    }
                } else {
                    settings.enableLibrarySeatStartReminder = false
                }
            }
        )
    }

    private var endReminderBinding: Binding<Bool> {
        Binding(
            get: { settings.enableLibrarySeatEndReminder },
            set: { newValue in
                if newValue {
                    Task {
                        let granted = (try? await UNUserNotificationCenter.current()
                            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                        await MainActor.run { settings.enableLibrarySeatEndReminder = granted }
                    }
                } else {
                    settings.enableLibrarySeatEndReminder = false
                }
            }
        )
    }

    private func rescheduleReminders() {
        Task {
            await NotificationHelper.scheduleLibrarySeatNotifications(
                reservations: NotificationHelper.cachedLibrarySeatReservations(),
                settings: settings
            )
        }
    }
}

/// 账号管理：切换、删除、添加账号与刷新数据。
struct LibrarySeatAccountsManageView: View {
    @Binding var profiles: [LibrarySeatProfile]
    let activeUsername: String
    let onSelect: (LibrarySeatProfile) -> Void
    let onDelete: (LibrarySeatProfile) -> Void
    let onAddAccount: () -> Void
    let onRefresh: @MainActor @Sendable () async -> Void

    @State private var isRefreshing = false

    var body: some View {
        List {
            Section("library.seat.account.section".localized) {
                if profiles.isEmpty {
                    Text("library.seat.account.empty".localized)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(profiles) { profile in
                        Button {
                            guard profile.username.caseInsensitiveCompare(activeUsername) != .orderedSame else { return }
                            onSelect(profile)
                        } label: {
                            HStack(spacing: 12) {
                                LibrarySeatAvatarView(profile: profile, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.displayName.isEmpty ? profile.username : profile.displayName)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                    if !profile.displayName.isEmpty && profile.displayName != profile.username {
                                        Text(profile.username)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if profile.username.caseInsensitiveCompare(activeUsername) == .orderedSame {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                profiles.removeAll { $0.username == profile.username }
                                onDelete(profile)
                            } label: {
                                Label("common.delete".localized, systemImage: "trash")
                            }
                        }
                    }
                }

                Button {
                    onAddAccount()
                } label: {
                    Label("library.seat.profile.add".localized, systemImage: "plus.circle.fill")
                }
            }

            Section {
                Button {
                    Task {
                        isRefreshing = true
                        await onRefresh()
                        isRefreshing = false
                    }
                } label: {
                    HStack {
                        Text("library.seat.account.refresh_data".localized)
                            .foregroundStyle(.primary)
                        Spacer()
                        if isRefreshing {
                            ProgressView()
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRefreshing)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle("library.seat.account.accounts".localized)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            // 始终以本地保存的原始账号数据为准，避免界面残留已删除/已退出账号。
            profiles = LibrarySeatProfileStore.load()
        }
    }
}
