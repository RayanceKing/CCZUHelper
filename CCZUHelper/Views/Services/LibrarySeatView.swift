//
//  LibrarySeatView.swift
//  CCZUHelper
//
//  图书馆选座：楼栋/房间/日期/时段筛选、座位查询、点选验证码预约、预约列表与取消。
//  网络层使用 CCZUKit 的 LibrarySeatApplication。
//

import SwiftUI
import CCZUKit

struct LibrarySeatView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.serviceEmbeddedNavigation) private var serviceEmbeddedNavigation
    @Environment(AppSettings.self) private var settings

    @AppStorage("library.seat.username") private var seatUsername = ""
    @AppStorage(LibrarySeatAutomationStore.noShowPolicyKey) private var noShowPolicyRaw = LibrarySeatNoShowPolicy.ignore.rawValue
    @AppStorage(LibrarySeatAutomationStore.preferredRoomKey) private var preferredRoomID = -1
    @State private var seatPassword = ""

    @State private var library: LibrarySeatApplication?
    @State private var isAuthenticated = false
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    @State private var tab: Tab = .today
    @State private var buildings: [LibraryBuilding] = []
    @State private var rooms: [LibraryRoom] = []
    @State private var selectedBuildingID: Int?
    @State private var selectedRoomID: Int?
    @State private var selectedDate = Date()
    @State private var beginDate = LibrarySeatView.timeDate(hour: 8, minute: 0)
    @State private var endDate = LibrarySeatView.timeDate(hour: 10, minute: 0)
    @State private var seats: [LibrarySeat] = []

    @State private var selectedSeat: IdentifiableSeat?
    @State private var seatStartTimes: [LibrarySeatTime] = []
    @State private var seatEndTimes: [LibrarySeatTime] = []
    @State private var selectedStartID: Int?
    @State private var selectedEndID: Int?
    /// 座位详情页内「定时预约」开关的草稿状态：点击右上角「预约」后才真正保存并生效。
    @State private var timedReservationEnabled = false
    @State private var pendingSeat: LibrarySeat?
    @State private var captchaChallenge: LibraryCaptchaChallenge?

    @State private var reservations: [LibraryReservation] = []
    @State private var showLogoutConfirmation = false
    @State private var showReserveSuccessAlert = false
    @State private var pendingCancelReservation: LibraryReservation?
    @State private var showCancelConfirmation = false

    @State private var profiles: [LibrarySeatProfile] = []
    @State private var showProfileMenu = false
    @State private var profileSheet: ProfileSheet?
    @State private var nextProfileSheet: ProfileSheet?
    @State private var pendingProfileSheet: ProfileSheet?
    @State private var pendingLogoutAlert = false

    @State private var statsDayOffset = 0
    @State private var roomStats: [Int: [LibraryRoomStat]] = [:]
    @State private var statsLoadedDate: String?
    @State private var isLoadingStats = false
    @State private var mapTarget: LibrarySeatMapTarget?
    @State private var didBootstrap = false
    @State private var automationTask: Task<Void, Never>?
    @State private var automationRevision = 0
    @State private var lastTimedPlanCheck = Date.distantPast
    @State private var loginTask: Task<LibrarySeatApplication?, Never>?
    @State private var lastLoginError: String?
    @State private var seatSearchTask: Task<Void, Never>?
    @State private var seatQueryRevision = 0

    private enum Tab: String, CaseIterable, Identifiable {
        case today
        case booking
        case reserve
        case reservations

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: return "library.seat.tab.today".localized
            case .booking: return "library.seat.tab.booking".localized
            case .reserve: return "library.seat.tab.reserve".localized
            case .reservations: return "library.seat.tab.reservations".localized
            }
        }
    }

    private struct IdentifiableSeat: Identifiable {
        let seat: LibrarySeat
        var id: Int { seat.id }
    }

    /// 账号菜单触发的 sheet；同一时间只维护一个 sheet 状态，避免同时呈现冲突。
    private enum ProfileSheet: String, Identifiable {
        case addAccount
        case accountSettings

        var id: String { rawValue }
    }

    private var dateString: String {
        LibrarySeatDateFormatter.string(from: selectedDate)
    }

    private var beginMinutes: Int {
        LibrarySeatView.minutes(from: beginDate)
    }

    private var endMinutes: Int {
        LibrarySeatView.minutes(from: endDate)
    }

    private var filteredRooms: [LibraryRoom] {
        guard let buildingID = selectedBuildingID else { return rooms }
        return rooms.filter { $0.buildingId == nil || $0.buildingId == buildingID }
    }

    /// 座位按座位号自然排序，避免服务端字典 values 的随机顺序导致乱序。
    private var sortedSeats: [LibrarySeat] {
        seats.sorted { lhs, rhs in
            let result = lhs.name.compare(rhs.name, options: [.numeric])
            return result == .orderedSame ? lhs.id < rhs.id : result == .orderedAscending
        }
    }

    private var activeProfile: LibrarySeatProfile {
        if let existing = profiles.first(where: {
            $0.username.caseInsensitiveCompare(seatUsername) == .orderedSame
        }) {
            return existing
        }
        return LibrarySeatProfile(username: seatUsername, displayName: library?.user?.name ?? "")
    }

    private var todayString: String {
        LibrarySeatDateFormatter.string(from: Date())
    }

    private var tomorrowString: String {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return LibrarySeatDateFormatter.string(from: tomorrow)
    }

    private var todayReservations: [LibraryReservation] {
        reservations
            .filter { $0.onDate == todayString }
            .sorted { ($0.begin ?? "") < ($1.begin ?? "") }
    }

    private var tomorrowReservations: [LibraryReservation] {
        reservations
            .filter { $0.onDate == tomorrowString }
            .sorted { ($0.begin ?? "") < ($1.begin ?? "") }
    }

    private var statsDate: Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: statsDayOffset, to: today) ?? today
    }

    var body: some View {
        #if os(macOS)
        NavigationStack { seatContent }
        #else
        if serviceEmbeddedNavigation {
            seatContent
        } else {
            NavigationStack { seatContent }
        }
        #endif
    }

    private var seatContent: some View {
        VStack(spacing: 0) {
            // 与竞赛查询一致的顶部标签栏：固定在列表上方，不参与列表的上下滚动。
            if library != nil {
                tabBar
                    .background(tabBarBackground)
            }
            List {
            if library == nil {
                // 启动恢复期间不闪现登录页；完成缓存恢复后仍无账号才展示登录表单。
                if didBootstrap {
                    loginSection
                }
            } else {
                switch tab {
                case .today:
                    todaySection
                case .booking:
                    bookingSection
                case .reserve:
                    reserveSection
                case .reservations:
                    reservationsSection
                }
            }

            if let infoMessage {
                Section {
                    Text(infoMessage)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
            if let errorMessage, library != nil {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .refreshable {
            await refreshAll()
        }
        }
        .navigationTitle("library.seat.title".localized)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !serviceEmbeddedNavigation {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("common.close".localized)
                }
            }
            if library != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showProfileMenu = true
                    } label: {
                        LibrarySeatAvatarView(profile: activeProfile, size: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("library.seat.profile.menu".localized)
                    .popover(isPresented: $showProfileMenu, arrowEdge: .top) {
                        profileMenu
                    }
                }
            }
        }
        .overlay {
            if isBusy && library != nil {
                ProgressView("common.loading".localized)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("settings.logout_confirm_title".localized, isPresented: $showLogoutConfirmation) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("library.seat.logout".localized, role: .destructive) {
                logout()
            }
        } message: {
            Text("settings.logout_confirm_message".localized)
        }
        .alert("library.seat.reserve.success".localized, isPresented: $showReserveSuccessAlert) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text("library.seat.reserve.success.message".localized)
        }
        .alert("library.seat.cancel.confirm.title".localized, isPresented: $showCancelConfirmation, presenting: pendingCancelReservation) { reservation in
            Button("common.cancel".localized, role: .cancel) {
                pendingCancelReservation = nil
            }
            Button("library.seat.cancel".localized, role: .destructive) {
                pendingCancelReservation = nil
                Task { await cancel(reservation) }
            }
        } message: { _ in
            Text("library.seat.cancel.confirm.message".localized)
        }
        .sheet(item: $selectedSeat) { item in seatDetailSheet(item) }
        .sheet(item: $captchaChallenge) { challenge in
            LibraryCaptchaView(
                challenge: challenge,
                onConfirm: { active, points in
                    Task { await confirmCaptcha(active, points: points) }
                },
                onRefresh: {
                    await refreshCaptcha()
                }
            )
        }
        .sheet(item: $profileSheet, onDismiss: handleProfileSheetDismissed) { sheet in
            switch sheet {
            case .addAccount:
                LibrarySeatAddAccountSheet { username, password in
                    await loginAs(username: username, password: password)
                }
            case .accountSettings:
                LibrarySeatAccountSettingsSheet(
                    profiles: $profiles,
                    activeUsername: $seatUsername,
                    reservations: reservations,
                    onSelect: { profile in
                        switchProfile(profile)
                    },
                    onDelete: { profile in
                        deleteProfile(profile)
                    },
                    onAddAccount: {
                        nextProfileSheet = .addAccount
                        profileSheet = nil
                    },
                    onRefresh: {
                        await refreshAll()
                        await loadRoomStats(force: true)
                    },
                    onLogout: {
                        pendingLogoutAlert = true
                        profileSheet = nil
                    }
                )
                .environment(settings)
            }
        }
        .navigationDestination(item: $mapTarget) { target in
            if let library {
                LibrarySeatMapView(library: library, target: target) { seat in
                    handleMapSelection(seat, target: target)
                }
            }
        }
        .onChange(of: noShowPolicyRaw) { _, _ in
            handleNoShowPolicyChange()
        }
        .onChange(of: selectedDate) { _, _ in
            normalizeTodayTimeRangeIfNeeded()
        }
        .onChange(of: selectedBuildingID) { _, _ in
            handleBuildingOrRoomChange()
        }
        .onChange(of: selectedRoomID) { _, _ in
            handleBuildingOrRoomChange()
        }
        .onChange(of: tab) { _, newTab in
            if newTab == .reserve {
                scheduleSeatSearchIfNeeded()
            } else {
                seatSearchTask?.cancel()
                seatSearchTask = nil
            }
        }
        .onChange(of: settings.username) { _, _ in
            syncAccountFromTeachingIfNeeded()
        }
        .onChange(of: settings.teachingLoginMethod) { _, _ in
            syncAccountFromTeachingIfNeeded()
        }
        .task {
            // 仅首次进入时恢复会话；从座位图等子页面返回不再重复登录与刷新。
            guard !didBootstrap else { return }
            didBootstrap = true
            normalizeTodayTimeRangeIfNeeded()
            if profiles.isEmpty {
                profiles = LibrarySeatProfileStore.load()
            }
            // 设置页已通过统一身份认证（SSO）登录时，自动同步该账号并静默登录
            if syncAccountFromTeachingIfNeeded() {
                return
            }
            if seatUsername.isEmpty {
                if let preferred = settings.username,
                   profiles.contains(where: { $0.username.caseInsensitiveCompare(preferred) == .orderedSame }) {
                    seatUsername = preferred
                } else {
                    seatUsername = profiles.first?.username ?? ""
                }
            }
            guard !seatUsername.isEmpty else { return }
            if seatPassword.isEmpty {
                seatPassword = KeychainHelper.read(
                    service: KeychainServices.librarySeatKeychain,
                    account: seatUsername
                ) ?? ""
            }
            guard !seatPassword.isEmpty else { return }
            if !profiles.contains(where: { $0.username.caseInsensitiveCompare(seatUsername) == .orderedSame }) {
                profiles = LibrarySeatProfileStore.upsert(
                    username: seatUsername,
                    displayName: library?.user?.name
                )
            }
            // 直接展示缓存（或上次的账号骨架），不显示登录页；随后在后台静默刷新账号信息。
            preparePlaceholderSession(username: seatUsername, password: seatPassword)
            if LibrarySeatCacheStore.load(username: seatUsername) != nil {
                applyCachedSnapshot(for: seatUsername)
            } else {
                reservations = NotificationHelper.cachedLibrarySeatReservations()
            }
            refreshNoShowAutomation()
            startAutomationLoop()
            Task { await silentRefresh() }
        }
    }

    // MARK: - Sections

    /// 初次进入的登录页：布局对齐主登录页（企业微信认证登录）样式。
    @ViewBuilder
    private var loginSection: some View {
        Section {
            VStack(spacing: 10) {
                Image("AppIcon-iOS-Default-128x128")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text("app.name".localized)
                    .font(.title)
                    .fontWeight(.bold)

                Text("app.subtitle".localized)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)

        Section {
            TextField("library.seat.username".localized, text: $seatUsername)
                .textContentType(.username)
                #if os(iOS) || os(tvOS) || os(visionOS)
                .textInputAutocapitalization(.never)
                #endif
                #if os(iOS)
                .keyboardType(.asciiCapable)
                #endif
                .autocorrectionDisabled()
                .disabled(isBusy)
                .accessibilityLabel("library.seat.username".localized)

            SecureField("library.seat.password".localized, text: $seatPassword)
                .textContentType(.password)
                .submitLabel(.go)
                .disabled(isBusy)
                .accessibilityLabel("library.seat.password".localized)
                .onSubmit {
                    guard canSubmitSeatLogin else { return }
                    Task { await login() }
                }
        } footer: {
            Text("library.seat.login_hint".localized)
        }

        Section {
            VStack(spacing: 10) {
                if #available(iOS 26.0, macOS 26.0, *) {
                    Button {
                        Task { await login() }
                    } label: {
                        seatLoginButtonLabel
                    }
                    .disabled(!canSubmitSeatLogin)
                    #if os(visionOS)
                    .buttonStyle(.borderedProminent)
                    #else
                    .buttonStyle(.glassProminent)
                    #endif
                    .controlSize(.large)
                    .buttonBorderShape(.automatic)
                } else {
                    Button {
                        Task { await login() }
                    } label: {
                        seatLoginButtonLabel
                    }
                    .disabled(!canSubmitSeatLogin)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .buttonBorderShape(.automatic)
                }

                Text("login.hint".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .listRowBackground(Color.clear)

        if let errorMessage {
            Section {
                TeachingErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var canSubmitSeatLogin: Bool {
        !isBusy
            && !seatUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !seatPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var seatLoginButtonLabel: some View {
        HStack {
            if isBusy {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
            } else {
                Text("library.seat.login".localized)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 与竞赛查询一致的 GlassEffectContainer 胶囊菜单栏，固定在页面顶部。
    @ViewBuilder
    private var tabBar: some View {
        Group {
            #if os(visionOS)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tabChips
                }
                .padding(.leading, 16)
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
            .ignoresSafeArea(edges: .horizontal)
            .padding(.vertical, 2)
            #else
            if #available(iOS 26.0, macOS 26.0, *) {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            tabChips
                        }
                        .padding(.leading, 16)
                        .padding(.vertical, 8)
                    }
                }
                .scrollClipDisabled()
                .ignoresSafeArea(edges: .horizontal)
                .padding(.vertical, 2)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        tabChips
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .scrollClipDisabled()
                .ignoresSafeArea(edges: .horizontal)
                .padding(.vertical, 2)
            }
            #endif
        }
    }

    @ViewBuilder
    private var tabChips: some View {
        ForEach(Tab.allCases) { item in
            if item == .booking {
                bookingMenu
            } else {
                CategoryButton(title: item.title, isSelected: tab == item) {
                    guard tab != item else { return }
                    tab = item
                }
            }
        }
    }

    /// 「预约」标签：下拉选择今天 / 明天，交互与竞赛查询的学院 / 级别筛选一致。
    private var bookingMenu: some View {
        Menu {
            ForEach(0..<2, id: \.self) { offset in
                Button {
                    selectBookingDay(offset)
                } label: {
                    if tab == .booking && statsDayOffset == offset {
                        Label(bookingDayTitle(offset), systemImage: "checkmark")
                    } else {
                        Text(bookingDayTitle(offset))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(Tab.booking.title)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .modifier(LibrarySeatFilterChipStyle(isSelected: tab == .booking))
        }
    }

    private func bookingDayTitle(_ offset: Int) -> String {
        offset == 0
            ? "library.seat.stats.date.today".localized
            : "library.seat.stats.date.tomorrow".localized
    }

    @MainActor
    private func selectBookingDay(_ offset: Int) {
        let wasBooking = tab == .booking
        let changed = statsDayOffset != offset
        statsDayOffset = offset
        tab = .booking
        guard changed || !wasBooking else { return }
        Task { await loadRoomStats() }
    }

    /// 胶囊外观：与竞赛查询筛选胶囊一致（选中蓝底白字 + iOS 26 玻璃）。
    private struct LibrarySeatFilterChipStyle: ViewModifier {
        let isSelected: Bool

        func body(content: Content) -> some View {
            content
                .font(.subheadline)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(chipFill)
                .modifier(CategoryButtonGlassModifier())
        }

        @ViewBuilder
        private var chipFill: some View {
            if #available(iOS 26.0, macOS 26.0, *) {
                Capsule().fill(isSelected ? Color.blue : Color.clear)
            } else {
                Capsule().fill(isSelected ? Color.blue : LibrarySeatView.chipBackgroundColor)
            }
        }
    }

    /// 标签栏底色：与列表分组背景一致，固定在列表上方时遮住滚动内容。
    private var tabBarBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #elseif os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color.clear
        #endif
    }

    private static var chipBackgroundColor: Color {
        #if os(macOS)
        return Color(nsColor: .controlBackgroundColor)
        #else
        return Color(.secondarySystemBackground)
        #endif
    }

    /// 右上角圆形姓氏头像点击后的账号菜单（Apple TV 风格，支持玻璃效果）。
    private var profileMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(profiles) { profile in
                let isActive = profile.username.caseInsensitiveCompare(seatUsername) == .orderedSame
                Button {
                    switchProfile(profile)
                } label: {
                    HStack(spacing: 14) {
                        LibrarySeatAvatarView(profile: profile, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.displayName.isEmpty ? profile.username : profile.displayName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !profile.displayName.isEmpty && profile.displayName != profile.username {
                                Text(profile.username)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 16)
                        if isActive {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 26))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.green)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background {
                        if isActive {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .fill(Color.primary.opacity(0.12))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            profileMenuRow(
                icon: "plus",
                title: "library.seat.profile.add".localized
            ) {
                pendingProfileSheet = .addAccount
                showProfileMenu = false
            }

            Divider()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

            profileMenuRow(
                icon: "gearshape",
                title: "library.seat.profile.settings".localized
            ) {
                pendingProfileSheet = .accountSettings
                showProfileMenu = false
            }
        }
        .padding(10)
        .frame(width: 300)
        .modifier(LibrarySeatProfileMenuBackground())
        .presentationBackground(.clear)
        .presentationCompactAdaptation(.popover)
        // 等 popover 完全收起后再呈现 sheet，避免两个模态同时弹出被系统忽略。
        .onDisappear {
            presentPendingProfileSheet()
        }
    }

    private func presentPendingProfileSheet() {
        guard let pending = pendingProfileSheet else { return }
        pendingProfileSheet = nil
        // popover 收起后紧跟 sheet 上滑，只留一个极短间隔避免转场重叠。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            profileSheet = pending
        }
    }

    private func handleProfileSheetDismissed() {
        // onDismiss 触发时当前 sheet 已完全收起，可直接衔接下一个弹窗。
        if let next = nextProfileSheet {
            nextProfileSheet = nil
            profileSheet = next
        } else if pendingLogoutAlert {
            pendingLogoutAlert = false
            showLogoutConfirmation = true
        }
    }

    private func profileMenuRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.primary.opacity(0.10)))
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 今日预约：按今天 / 明天分组展示。
    @ViewBuilder
    private var todaySection: some View {
        Section("library.seat.stats.date.today".localized) {
            if todayReservations.isEmpty {
                Text("library.seat.today.empty".localized)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(todayReservations, id: \.id) { reservation in
                    reservationRow(reservation)
                }
            }
        }

        Section("library.seat.stats.date.tomorrow".localized) {
            if tomorrowReservations.isEmpty {
                Text("library.seat.today.empty".localized)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tomorrowReservations, id: \.id) { reservation in
                    reservationRow(reservation)
                }
            }
        }
    }

    /// 预约：场馆余座列表，日期通过标签栏「预约」下拉切换。
    @ViewBuilder
    private var bookingSection: some View {
        if isLoadingStats {
            Section {
                HStack {
                    Spacer()
                    ProgressView("common.loading".localized)
                    Spacer()
                }
            }
        }

        if roomStats.isEmpty && !isLoadingStats {
            Section {
                Text("library.seat.stats.empty".localized)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(buildings, id: \.id) { building in
                let stats = roomStats[building.id] ?? []
                if !stats.isEmpty {
                    Section(building.name) {
                        ForEach(stats) { stat in
                            roomStatRow(stat)
                        }
                    }
                }
            }
        }
    }

    private func roomStatRow(_ stat: LibraryRoomStat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(stat.room)
                    .font(.headline)
                Text("library.seat.stats.floor".localized(with: stat.floor))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("library.seat.stats.remaining".localized(with: stat.free, stat.totalSeats))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(stat.free > 0 ? .primary : .secondary)
            }
            ProgressView(
                value: Double(max(stat.totalSeats - stat.free, 0)),
                total: Double(max(stat.totalSeats, 1))
            )
            .tint(stat.free > 0 ? Color.accentColor : .gray)
            HStack(spacing: 12) {
                Text("library.seat.stats.detail".localized(
                    with: stat.inUse ?? 0,
                    stat.reserved ?? 0,
                    stat.away ?? 0,
                    stat.maxHour ?? 0
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    openSeatMap(for: stat)
                } label: {
                    Label("library.seat.stats.seat_map".localized, systemImage: "square.grid.3x3")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }

    private var reserveSection: some View {
        Group {
            Section("library.seat.condition".localized) {
                Picker("library.seat.building".localized, selection: $selectedBuildingID) {
                    Text("library.seat.select".localized).tag(nil as Int?)
                    ForEach(buildings, id: \.id) { building in
                        Text(building.name).tag(building.id as Int?)
                    }
                }
                Picker("library.seat.room".localized, selection: $selectedRoomID) {
                    Text("library.seat.select".localized).tag(nil as Int?)
                    ForEach(filteredRooms, id: \.id) { room in
                        Text(room.name).tag(room.id as Int?)
                    }
                }
                DatePicker("library.seat.date".localized, selection: $selectedDate, displayedComponents: .date)
                DatePicker("library.seat.start_time".localized, selection: $beginDate, displayedComponents: .hourAndMinute)
                    .onChange(of: beginDate) { _, newValue in
                        // 今天开始时间必须晚于当前时间并对齐到整点/半点
                        if Calendar.current.isDateInToday(selectedDate) {
                            normalizeTodayTimeRangeIfNeeded()
                        }
                        // 结束时间不能早于（或等于）开始时间，自动顺延 1 小时
                        if endDate <= beginDate {
                            endDate = beginDate.addingTimeInterval(3600)
                        }
                    }
                DatePicker(
                    "library.seat.end_time".localized,
                    selection: $endDate,
                    in: beginDate.addingTimeInterval(60)...,
                    displayedComponents: .hourAndMinute
                )

                Button {
                    Task { await searchSeats() }
                } label: {
                    HStack {
                        Spacer()
                        Text("library.seat.search".localized)
                        Spacer()
                    }
                }
                .disabled(isBusy || selectedRoomID == nil || endMinutes <= beginMinutes)
            }

            Section("library.seat.seats".localized) {
                if seats.isEmpty {
                    Text("library.seat.no_seats".localized)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 10) {
                        ForEach(sortedSeats, id: \.id) { seat in
                            Button {
                                selectSeat(seat)
                            } label: {
                                VStack(spacing: 4) {
                                    Text(seat.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text(LibrarySeatView.statusText(seat))
                                        .font(.caption2)
                                        .foregroundStyle(LibrarySeatView.statusColor(seat))
                                    HStack(spacing: 2) {
                                        if seat.window { Image(systemName: "window.shade.open") }
                                        if seat.power { Image(systemName: "bolt.fill") }
                                        if seat.computer { Image(systemName: "desktopcomputer") }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .frame(height: 12)
                                }
                                .frame(maxWidth: .infinity, minHeight: 60)
                                .padding(6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(LibrarySeatView.statusColor(seat).opacity(0.10))
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!seat.enabled || LibrarySeatView.statusText(seat) != "FREE")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 座位详情：座位信息、预约时段与自动化选项；预约按钮固定在右上角。
    @ViewBuilder
    private func seatDetailSheet(_ item: IdentifiableSeat) -> some View {
        let seat = item.seat
        let _ = automationRevision
        NavigationStack {
            List {
                Section {
                    Text("\(seat.name) · \(seat.roomName ?? "")")
                        .font(.headline)
                    LabeledContent("library.seat.status".localized, value: LibrarySeatView.statusText(seat))
                }

                Section("library.seat.time".localized) {
                    Picker("library.seat.start_time".localized, selection: $selectedStartID) {
                        Text("library.seat.select".localized).tag(nil as Int?)
                        ForEach(seatStartTimes) { time in
                            Text(time.value).tag(time.id as Int?)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: selectedStartID) { _, newValue in
                        if let start = newValue {
                            Task { await loadEndTimes(for: seat, start: start) }
                        }
                    }
                    Picker("library.seat.end_time".localized, selection: $selectedEndID) {
                        Text("library.seat.select".localized).tag(nil as Int?)
                        ForEach(seatEndTimes) { time in
                            Text(time.value).tag(time.id as Int?)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Picker("library.seat.no_show.title".localized, selection: noShowPolicyBinding) {
                        ForEach(LibrarySeatNoShowPolicy.allCases) { policy in
                            Text(policy.title).tag(policy)
                        }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    Text("library.seat.no_show.footer".localized)
                }

                Section {
                    Picker("library.seat.room.title".localized, selection: $preferredRoomID) {
                        Text("library.seat.room.auto".localized).tag(-1)
                        ForEach(rooms.sorted { $0.name < $1.name }) { room in
                            Text(room.name).tag(room.id)
                        }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    Text("library.seat.room.footer".localized)
                }

                Section {
                    Toggle(isOn: $timedReservationEnabled) {
                        Label("library.seat.timed.title".localized, systemImage: "clock")
                    }
                } footer: {
                    Text("library.seat.timed.footer".localized)
                }
            }
            .navigationTitle("library.seat.seat_detail".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
                        Button(role: .close) {
                            selectedSeat = nil
                        }
                    } else {
                        Button {
                            selectedSeat = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("common.close".localized)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("library.seat.reserve.short".localized) {
                        reserveTapped(for: seat)
                    }
                    .disabled(isBusy || selectedStartID == nil || selectedEndID == nil)
                }
            }
        }
    }

    private var canReserveSelectedSeat: Bool {
        guard let start = selectedStartID, let end = selectedEndID else { return false }
        return end > start
    }

    private var noShowPolicyBinding: Binding<LibrarySeatNoShowPolicy> {
        Binding(
            get: { LibrarySeatNoShowPolicy(rawValue: noShowPolicyRaw) ?? .ignore },
            set: { newValue in
                noShowPolicyRaw = newValue.rawValue
            }
        )
    }

    private func timedPlanID(for seat: LibrarySeat) -> String? {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !username.isEmpty,
              let start = selectedStartID,
              let end = selectedEndID,
              end > start else { return nil }
        return "\(username)-\(seat.id)-\(dateString)-\(start)-\(end)"
    }

    /// 创建定时预约计划：当天有进行中的预约时等待其结束/被取消，否则立即自动预约当前时段。
    private func makeTimedPlan(for seat: LibrarySeat) -> LibrarySeatTimedPlan? {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty,
              let id = timedPlanID(for: seat),
              let start = selectedStartID,
              let end = selectedEndID else { return nil }
        let now = Date()
        let today = LibrarySeatDateFormatter.string(from: now)
        let waiting = reservations
            .filter { LibrarySeatView.isActiveReservation($0) && $0.onDate == today }
            .compactMap { reservation -> (LibraryReservation, Date)? in
                guard let endDate = LibrarySeatAutomation.dateTime(date: reservation.onDate, time: reservation.end),
                      endDate > now else { return nil }
                return (reservation, endDate)
            }
            .sorted { $0.1 > $1.1 }
            .first
        return LibrarySeatTimedPlan(
            id: id,
            username: username,
            seatId: seat.id,
            seatName: seat.name,
            roomId: seat.roomId,
            roomName: seat.roomName,
            date: dateString,
            startTime: start,
            endTime: end,
            triggerAt: waiting?.1 ?? now,
            waitingReservationID: waiting?.0.id,
            createdAt: now
        )
    }

    /// 点击右上角「预约」：开启定时预约时保存计划并启动自动预约（含验证码识别），否则走手动验证码流程。
    @MainActor
    private func reserveTapped(for seat: LibrarySeat) {
        guard canReserveSelectedSeat else { return }
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if timedReservationEnabled {
            guard !username.isEmpty else {
                errorMessage = LibrarySeatFeatureError.noTimeSlot.localizedDescription
                return
            }
            guard let plan = makeTimedPlan(for: seat) else {
                errorMessage = LibrarySeatFeatureError.noTimeSlot.localizedDescription
                return
            }
            selectedSeat = nil
            LibrarySeatAutomationStore.savePlan(plan)
            automationRevision += 1
            Task {
                await LibrarySeatAutomation.requestNotificationAuthorization()
                await automationTick()
            }
        } else {
            if let existing = LibrarySeatAutomationStore.plan(for: username),
               existing.seatId == seat.id,
               existing.date == dateString {
                LibrarySeatAutomationStore.removePlan(username: username)
                automationRevision += 1
            }
            selectedSeat = nil
            Task { await loadCaptcha() }
        }
    }

    /// 根据当前预约和「未签到时」策略重建未签到自动取消任务。
    @MainActor
    private func refreshNoShowAutomation() {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else { return }
        guard LibrarySeatAutomationStore.noShowPolicy() == .autoCancel else {
            LibrarySeatAutomationStore.saveJobs([], username: username)
            return
        }
        let now = Date()
        var jobs: [LibrarySeatNoShowJob] = []
        for reservation in reservations where LibrarySeatAutomation.needsCheckIn(reservation) {
            guard let beginDate = LibrarySeatAutomation.dateTime(date: reservation.onDate, time: reservation.begin) else { continue }
            if let endDate = LibrarySeatAutomation.dateTime(date: reservation.onDate, time: reservation.end),
               endDate < now.addingTimeInterval(-60) {
                continue
            }
            let deadline = beginDate.addingTimeInterval(LibrarySeatAutomation.checkInTimeout)
            // 已过去很久的预约不在本地重复处理。
            if deadline < now.addingTimeInterval(-2 * 3600) { continue }
            jobs.append(
                LibrarySeatNoShowJob(
                    username: username,
                    reservationId: reservation.id,
                    location: reservation.location ?? reservation.receipt ?? "",
                    date: reservation.onDate,
                    begin: reservation.begin ?? "",
                    deadline: deadline
                )
            )
        }
        LibrarySeatAutomationStore.saveJobs(jobs, username: username)
    }

    @MainActor
    private func handleNoShowPolicyChange() {
        refreshNoShowAutomation()
        guard LibrarySeatAutomationStore.noShowPolicy() == .autoCancel else { return }
        Task {
            await LibrarySeatAutomation.requestNotificationAuthorization()
            await automationTick()
        }
    }

    private func startAutomationLoop() {
        automationTask?.cancel()
        automationTask = Task { @MainActor in
            while !Task.isCancelled {
                await automationTick()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// 自动化心跳：处理到点的未签到自动取消与定时预约。
    @MainActor
    private func automationTick() async {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else { return }

        if LibrarySeatAutomationStore.noShowPolicy() == .autoCancel {
            let dueJobs = LibrarySeatAutomationStore.jobs(for: username).filter { $0.deadline <= Date() }
            for job in dueJobs {
                LibrarySeatAutomationStore.removeJob(id: job.id)
                let outcome = await LibrarySeatAutomation.cancelNoShow(job)
                if outcome == .cancelled {
                    let location = job.location.isEmpty ? "library.seat.title".localized : job.location
                    infoMessage = "library.seat.automation.no_show.body".localized(with: location, job.begin)
                    await loadReservations()
                }
            }
        }

        guard var plan = LibrarySeatAutomationStore.plan(for: username) else { return }
        var shouldRun = plan.triggerAt <= Date()
        if !shouldRun, let waitingID = plan.waitingReservationID {
            if Date().timeIntervalSince(lastTimedPlanCheck) >= 20 {
                lastTimedPlanCheck = Date()
                if let library = await ensureSession(silent: true),
                   let live = try? await library.getReservations() {
                    let stillWaiting = live.contains {
                        $0.id == waitingID && LibrarySeatView.isActiveReservation($0)
                    }
                    if !stillWaiting {
                        plan.triggerAt = Date()
                        LibrarySeatAutomationStore.savePlan(plan)
                        shouldRun = true
                    }
                }
            }
        }
        guard shouldRun else { return }

        LibrarySeatAutomationStore.removePlan(username: username)
        automationRevision += 1
        let result = await LibrarySeatAutomation.attemptTimedReservation(
            plan,
            preferredRoomID: preferredRoomID >= 0 ? preferredRoomID : nil
        )
        switch result {
        case .success(let seatName):
            infoMessage = "library.seat.automation.timed.success_body".localized(
                with: seatName,
                plan.date,
                LibrarySeatAutomation.minutesText(plan.startTime),
                LibrarySeatAutomation.minutesText(plan.endTime)
            )
            await loadReservations()
        case .failure(let message):
            errorMessage = message
        }
    }

    /// 用户提前取消正在被定时预约等待的预约时，立即触发自动预约。
    private func triggerWaitingTimedPlanIfNeeded(cancelledID: Int) {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty,
              var plan = LibrarySeatAutomationStore.plan(for: username),
              plan.waitingReservationID == cancelledID else { return }
        plan.triggerAt = Date()
        LibrarySeatAutomationStore.savePlan(plan)
        Task { await automationTick() }
    }

    @ViewBuilder
    private var reservationsSection: some View {
        Section("library.seat.reservations".localized) {
            if reservations.isEmpty {
                Text("library.seat.no_reservations".localized)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(reservations, id: \.id) { reservation in
                    reservationRow(reservation)
                }
            }
        }
    }

    /// 预约记录行：长按弹出「一键续约 / 取消预约」菜单。
    @ViewBuilder
    private func reservationRow(_ reservation: LibraryReservation) -> some View {
        if LibrarySeatView.canCancel(reservation) {
            reservationRowContent(reservation)
                .contentShape(Rectangle())
                .contextMenu {
                    Button {
                        Task { await renew(reservation) }
                    } label: {
                        Label("library.seat.renew".localized, systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        pendingCancelReservation = reservation
                        showCancelConfirmation = true
                    } label: {
                        Label("library.seat.cancel".localized, systemImage: "xmark.circle")
                    }
                }
        } else {
            reservationRowContent(reservation)
        }
    }

    private func reservationRowContent(_ reservation: LibraryReservation) -> some View {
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
        .padding(.vertical, 4)
    }

    /// 退出座位系统登录态：清空内存会话、已存密码、本地快照与页面数据，回到登录表单。
    @MainActor
    private func logout() {
        let account = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty {
            _ = KeychainHelper.delete(
                service: KeychainServices.librarySeatKeychain,
                account: account
            )
            LibrarySeatCacheStore.remove(username: account)
            LibrarySeatAutomationStore.removeAll(username: account)
            // 手动退出登录即删除该账号的本地资料，避免账号菜单/账户管理页残留头像与条目。
            profiles = LibrarySeatProfileStore.remove(username: account)
        }
        seatUsername = ""
        seatPassword = ""
        tab = .today
        resetSessionState()
        showProfileMenu = false
        profileSheet = nil
        nextProfileSheet = nil
        pendingProfileSheet = nil
        pendingLogoutAlert = false
        automationRevision += 1
        Task {
            await NotificationHelper.removeAllLibrarySeatNotifications()
            NotificationHelper.clearLibrarySeatReservationsCache()
        }
    }

    /// 建立未登录的会话占位，让界面立即用缓存渲染；真正发起网络请求前再按需登录。
    @MainActor
    private func preparePlaceholderSession(username: String, password: String) {
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUsername.isEmpty, !trimmedPassword.isEmpty else {
            library = nil
            isAuthenticated = false
            return
        }
        library = LibrarySeatApplication(
            username: trimmedUsername,
            password: trimmedPassword,
            requestSigner: LibrarySeatSigner.forSDK
        )
        isAuthenticated = false
    }

    /// 设置页当前已登录的统一身份认证（SSO）账号凭据。
    private func syncedTeachingCredentials() -> (username: String, password: String)? {
        guard settings.isLoggedIn,
              settings.teachingLoginMethod == .sso,
              let username = settings.username?.trimmingCharacters(in: .whitespacesAndNewlines),
              !username.isEmpty,
              let account = AccountSyncManager.retrieveAccountFromiCloud(preferredUsername: username),
              account.username.caseInsensitiveCompare(username) == .orderedSame,
              !account.password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return (username, account.password.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 将设置页的 SSO 账号同步为当前座位系统账号；账号变化时重置会话并静默登录。
    @MainActor
    @discardableResult
    private func syncAccountFromTeachingIfNeeded() -> Bool {
        guard let synced = syncedTeachingCredentials() else { return false }
        let sameAccount = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(synced.username) == .orderedSame
        if !sameAccount {
            resetSessionState()
            tab = .today
        }
        let needsRefresh = !sameAccount || seatPassword != synced.password || library == nil
        if needsRefresh {
            seatUsername = synced.username
            seatPassword = synced.password
            KeychainHelper.save(
                service: KeychainServices.librarySeatKeychain,
                account: synced.username,
                password: synced.password,
                synchronizable: true
            )
            profiles = LibrarySeatProfileStore.upsert(
                username: synced.username,
                displayName: settings.userDisplayName
            )
            preparePlaceholderSession(username: synced.username, password: synced.password)
            if LibrarySeatCacheStore.load(username: synced.username) != nil {
                applyCachedSnapshot(for: synced.username)
            } else {
                reservations = NotificationHelper.cachedLibrarySeatReservations()
            }
            refreshNoShowAutomation()
            startAutomationLoop()
            Task { await silentRefresh() }
        }
        return true
    }

    /// 当前时间之后下一个整点/半点（严格大于当前时间）。
    private static func nextHalfHourMinutes(after date: Date = Date()) -> Int {
        let calendar = Calendar.current
        let seconds = calendar.component(.hour, from: date) * 3600
            + calendar.component(.minute, from: date) * 60
            + calendar.component(.second, from: date)
        let step = 30 * 60
        let next = (seconds / step + 1) * step
        return next / 60
    }

    /// 日期为今天时，把已过去的开始时间顺延到当前时间之后的整点/半点，避免默认时段无座导致自动切到次日。
    @MainActor
    private func normalizeTodayTimeRangeIfNeeded(now: Date = Date()) {
        guard Calendar.current.isDateInToday(selectedDate) else { return }
        let earliest = Self.nextHalfHourMinutes(after: now)
        guard earliest < Self.closingMinutes else {
            // 今天已无法预约，直接切到次日默认时段
            if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) {
                selectedDate = tomorrow
                beginDate = Self.timeDate(hour: Self.openingMinutes / 60, minute: Self.openingMinutes % 60)
                endDate = Self.timeDate(hour: 10, minute: 0)
            }
            return
        }
        let currentBegin = Self.minutes(from: beginDate)
        let snapped = currentBegin % 30 == 0 ? currentBegin : ((currentBegin / 30) + 1) * 30
        let latestStart = Self.closingMinutes - 30
        let newBegin = min(max(earliest, snapped), latestStart)
        guard newBegin != currentBegin else { return }
        let duration = max(Self.minutes(from: endDate) - currentBegin, 60)
        var newEnd = min(newBegin + duration, Self.closingMinutes)
        if newEnd <= newBegin { newEnd = min(newBegin + 60, Self.closingMinutes) }
        beginDate = Self.timeDate(hour: newBegin / 60, minute: newBegin % 60)
        endDate = Self.timeDate(hour: newEnd / 60, minute: newEnd % 60)
    }

    /// 清空当前账号在内存中的会话与页面数据（不清除账号列表与密码）。
    @MainActor
    private func resetSessionState() {
        loginTask?.cancel()
        loginTask = nil
        seatSearchTask?.cancel()
        seatSearchTask = nil
        seatQueryRevision += 1
        library = nil
        isAuthenticated = false
        buildings = []
        rooms = []
        selectedBuildingID = nil
        selectedRoomID = nil
        seats = []
        selectedSeat = nil
        pendingSeat = nil
        captchaChallenge = nil
        seatStartTimes = []
        seatEndTimes = []
        selectedStartID = nil
        selectedEndID = nil
        reservations = []
        roomStats = [:]
        statsLoadedDate = nil
        statsDayOffset = 0
        mapTarget = nil
        infoMessage = nil
        errorMessage = nil
    }

    /// 从本地快照恢复界面数据；存在快照时返回 true，调用方据此跳过自动联网刷新。
    @MainActor
    @discardableResult
    private func applyCachedSnapshot(for username: String) -> Bool {
        guard let snapshot = LibrarySeatCacheStore.load(username: username) else { return false }
        buildings = snapshot.buildings
        rooms = snapshot.rooms
        reservations = snapshot.reservations
        normalizeBuildingAndRoomSelection()
        statsDayOffset = snapshot.statsDayOffset
        let currentStatsDate = LibrarySeatDateFormatter.string(from: statsDate)
        if snapshot.statsDate == currentStatsDate, !snapshot.roomStats.isEmpty {
            roomStats = snapshot.roomStats
            statsLoadedDate = snapshot.statsDate
        } else {
            roomStats = [:]
            statsLoadedDate = nil
        }
        NotificationHelper.cacheLibrarySeatReservations(reservations)
        return true
    }

    /// 把当前账号的最新数据写入本地快照，供下次进入时直接展示。
    @MainActor
    private func persistSnapshot() {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else { return }
        guard !buildings.isEmpty || !rooms.isEmpty || !reservations.isEmpty || !roomStats.isEmpty else { return }
        let displayName = profiles.first(where: {
            $0.username.caseInsensitiveCompare(username) == .orderedSame
        })?.displayName
        let snapshot = LibrarySeatSnapshot(
            username: username,
            displayName: displayName?.isEmpty == true ? nil : displayName,
            buildings: buildings,
            rooms: rooms,
            reservations: reservations,
            roomStats: roomStats,
            statsDate: statsLoadedDate,
            statsDayOffset: statsDayOffset,
            updatedAt: Date()
        )
        LibrarySeatCacheStore.save(snapshot)
    }

    /// 确保当前账号已登录：已有认证会话直接复用，否则用保存的密码按需登录。
    /// 多个调用同时需要登录时复用同一个登录任务，避免并发登录互相清除 Cookie。
    @MainActor
    private func ensureSession(silent: Bool = false) async -> LibrarySeatApplication? {
        if let library, isAuthenticated {
            return library
        }
        if let loginTask {
            let result = await loginTask.value
            if result == nil, !silent {
                errorMessage = lastLoginError
            }
            return result
        }
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        var password = seatPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        if password.isEmpty {
            password = KeychainHelper.read(
                service: KeychainServices.librarySeatKeychain,
                account: username
            ) ?? ""
            seatPassword = password
        }
        guard !username.isEmpty, !password.isEmpty else {
            if !silent {
                errorMessage = LibrarySeatFeatureError.credentialsMissing.localizedDescription
            }
            return nil
        }
        lastLoginError = nil
        let task = Task { @MainActor in
            await performLogin(username: username, password: password, silent: silent)
        }
        loginTask = task
        let result = await task.value
        loginTask = nil
        return result
    }

    /// 执行实际登录并写回会话与资料；静默模式下失败不展示错误。
    @MainActor
    private func performLogin(username: String, password: String, silent: Bool) async -> LibrarySeatApplication? {
        let target = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let app = LibrarySeatApplication(
                username: target,
                password: password,
                requestSigner: LibrarySeatSigner.forSDK
            )
            let user = try await app.login()
            guard !Task.isCancelled else { return nil }
            // 登录期间若已切换/退出账号，丢弃本次结果避免污染当前账号状态。
            guard seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(target) == .orderedSame else {
                return nil
            }
            library = app
            isAuthenticated = true
            seatPassword = password
            KeychainHelper.save(
                service: KeychainServices.librarySeatKeychain,
                account: target,
                password: password,
                synchronizable: true
            )
            let displayName = user.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !displayName.isEmpty || !profiles.contains(where: {
                $0.username.caseInsensitiveCompare(target) == .orderedSame
            }) {
                profiles = LibrarySeatProfileStore.upsert(
                    username: target,
                    displayName: displayName.isEmpty ? nil : displayName
                )
            }
            return app
        } catch {
            let message = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
            lastLoginError = message
            if !silent {
                errorMessage = message
            }
            return nil
        }
    }

    /// 进入页面后在后台静默登录并刷新馆区、阅览室与预约记录；失败时保留缓存不打扰用户。
    @MainActor
    private func silentRefresh() async {
        let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let library = await ensureSession(silent: true) else { return }
        do {
            async let buildingsRequest = library.getBuildings()
            async let roomsRequest = library.getRooms()
            async let reservationsRequest = library.getReservations()
            let (newBuildings, newRooms, newReservations) = try await (buildingsRequest, roomsRequest, reservationsRequest)
            guard seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(username) == .orderedSame else { return }
            buildings = newBuildings
            rooms = newRooms
            reservations = newReservations
            normalizeBuildingAndRoomSelection()
            await syncReservationNotifications()
            persistSnapshot()
        } catch {
            // 静默刷新失败时保留本地缓存。
        }
    }

    // MARK: - Actions

    @MainActor
    private func login() async {
        _ = await loginAs(username: seatUsername, password: seatPassword)
    }

    /// 登录指定账号并更新当前会话与资料列表；成功返回 nil，失败返回错误文案。
    @MainActor
    private func loginAs(username rawUsername: String, password rawPassword: String) async -> String? {
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = rawPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty else {
            let message = LibrarySeatFeatureError.credentialsMissing.localizedDescription
            errorMessage = message
            return message
        }
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        loginTask?.cancel()
        loginTask = nil
        defer { isBusy = false }
        do {
            // CCZUKit 新版为座位系统保留独立客户端 / Cookie 会话，不能复用教务登录态。
            let app = LibrarySeatApplication(username: username, password: password, requestSigner: LibrarySeatSigner.forSDK)
            let user = try await app.login()
            KeychainHelper.save(
                service: KeychainServices.librarySeatKeychain,
                account: username,
                password: password,
                synchronizable: true
            )
            seatUsername = username
            seatPassword = password
            let displayName = user.name.trimmingCharacters(in: .whitespacesAndNewlines)
            profiles = LibrarySeatProfileStore.upsert(
                username: username,
                displayName: displayName.isEmpty ? nil : displayName
            )
            library = app
            isAuthenticated = true
            roomStats = [:]
            statsLoadedDate = nil
            await refreshAll()
            startAutomationLoop()
            return nil
        } catch {
            let message = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
            errorMessage = message
            return message
        }
    }

    @MainActor
    private func switchProfile(_ profile: LibrarySeatProfile) {
        showProfileMenu = false
        guard profile.username.caseInsensitiveCompare(seatUsername) != .orderedSame || library == nil else { return }
        let password = KeychainHelper.read(
            service: KeychainServices.librarySeatKeychain,
            account: profile.username
        ) ?? ""
        seatUsername = profile.username
        seatPassword = password
        resetSessionState()
        guard !password.isEmpty else {
            tab = .today
            return
        }
        // 切换账号立即展示该账号缓存/骨架，随后后台静默刷新。
        preparePlaceholderSession(username: profile.username, password: password)
        if LibrarySeatCacheStore.load(username: profile.username) != nil {
            applyCachedSnapshot(for: profile.username)
        }
        refreshNoShowAutomation()
        automationRevision += 1
        Task { await silentRefresh() }
    }

    @MainActor
    private func deleteProfile(_ profile: LibrarySeatProfile) {
        _ = KeychainHelper.delete(
            service: KeychainServices.librarySeatKeychain,
            account: profile.username
        )
        LibrarySeatCacheStore.remove(username: profile.username)
        profiles = LibrarySeatProfileStore.remove(username: profile.username)
        if profile.username.caseInsensitiveCompare(seatUsername) == .orderedSame {
            logout()
        }
    }

    @MainActor
    private func loadRoomStats(force: Bool = false) async {
        let date = LibrarySeatDateFormatter.string(from: statsDate)
        if !force, statsLoadedDate == date, !roomStats.isEmpty { return }
        guard let library = await ensureSession() else { return }
        isLoadingStats = true
        errorMessage = nil
        defer { isLoadingStats = false }
        do {
            if buildings.isEmpty {
                buildings = try await library.getBuildings()
            }
            var result: [Int: [LibraryRoomStat]] = [:]
            for building in buildings {
                result[building.id] = try await library.getRoomStats(buildingId: building.id, date: date)
            }
            roomStats = result
            statsLoadedDate = date
            persistSnapshot()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func openSeatMap(for stat: LibraryRoomStat) {
        Task {
            isBusy = true
            defer { isBusy = false }
            guard await ensureSession() != nil else { return }
            let date = LibrarySeatDateFormatter.string(from: statsDate)
            let begin: Int
            if Calendar.current.isDateInToday(statsDate) {
                let now = LibrarySeatView.minutes(from: Date())
                let rounded = ((now + 4) / 5) * 5
                begin = min(max(rounded, LibrarySeatView.openingMinutes), LibrarySeatView.closingMinutes)
            } else {
                begin = LibrarySeatView.openingMinutes
            }
            mapTarget = LibrarySeatMapTarget(
                roomId: stat.roomId,
                roomName: stat.room,
                date: date,
                begin: begin
            )
        }
    }

    @MainActor
    private func handleMapSelection(_ seat: LibrarySeat, target: LibrarySeatMapTarget) {
        selectedDate = Self.dateOnly(from: target.date) ?? Date()
        if let room = rooms.first(where: { $0.id == target.roomId }) {
            selectedRoomID = room.id
            if let buildingId = room.buildingId {
                selectedBuildingID = buildingId
            }
        }
        beginDate = Self.timeDate(hour: target.begin / 60, minute: target.begin % 60)
        if endDate <= beginDate {
            endDate = beginDate.addingTimeInterval(3600)
        }
        Task {
            // 等座位图页面完成返回动画后再弹出座位详情与验证码流程。
            try? await Task.sleep(nanoseconds: 400_000_000)
            selectSeat(seat)
        }
    }

    @MainActor
    private func refreshAll() async {
        guard let library = await ensureSession() else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            async let buildingsRequest = library.getBuildings()
            async let roomsRequest = library.getRooms()
            async let reservationsRequest = library.getReservations()
            let (newBuildings, newRooms, newReservations) = try await (buildingsRequest, roomsRequest, reservationsRequest)
            buildings = newBuildings
            rooms = newRooms
            reservations = newReservations
            normalizeBuildingAndRoomSelection()
            await syncReservationNotifications()
            statsLoadedDate = nil
            roomStats = [:]
            if tab == .booking {
                await loadRoomStats(force: true)
            }
            persistSnapshot()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 预约数据更新后同步缓存与本地提醒。
    @MainActor
    private func syncReservationNotifications() async {
        NotificationHelper.cacheLibrarySeatReservations(reservations)
        await NotificationHelper.scheduleLibrarySeatNotifications(reservations: reservations, settings: settings)
        refreshNoShowAutomation()
    }

    /// 馆区与阅览室保持一致：馆区变化或数据刷新后，阅览室始终有合法的默认值。
    @MainActor
    private func normalizeBuildingAndRoomSelection() {
        if let buildingID = selectedBuildingID, buildings.contains(where: { $0.id == buildingID }) {
            // 保留已选馆区
        } else {
            selectedBuildingID = buildings.first?.id
        }
        if let roomID = selectedRoomID, filteredRooms.contains(where: { $0.id == roomID }) {
            // 保留当前馆区内的阅览室
        } else {
            selectedRoomID = filteredRooms.first?.id
        }
    }

    /// 馆区或阅览室变化后：清空旧馆区的座位结果，待馆区和阅览室都确定后再查询。
    @MainActor
    private func handleBuildingOrRoomChange() {
        normalizeBuildingAndRoomSelection()
        seats = []
        seatQueryRevision += 1
        scheduleSeatSearchIfNeeded()
    }

    /// 在预约页且馆区、阅览室均已确定时，防抖触发座位查询。
    @MainActor
    private func scheduleSeatSearchIfNeeded() {
        guard tab == .reserve, library != nil,
              selectedBuildingID != nil, selectedRoomID != nil else {
            seatSearchTask?.cancel()
            seatSearchTask = nil
            return
        }
        seatSearchTask?.cancel()
        seatSearchTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await searchSeats()
        }
    }

    @MainActor
    private func searchSeats() async {
        seatQueryRevision += 1
        let revision = seatQueryRevision
        guard let buildingID = selectedBuildingID, let roomID = selectedRoomID else { return }
        normalizeTodayTimeRangeIfNeeded()
        guard endMinutes > beginMinutes else {
            errorMessage = LibrarySeatFeatureError.timeRangeInvalid.localizedDescription
            return
        }
        guard let library = await ensureSession() else { return }
        guard revision == seatQueryRevision,
              selectedBuildingID == buildingID, selectedRoomID == roomID else { return }
        isBusy = true
        errorMessage = nil
        defer {
            if revision == seatQueryRevision { isBusy = false }
        }
        do {
            let targetDate = selectedDate
            let begin = beginMinutes
            let end = endMinutes
            var result = try await library.searchSeats(
                roomId: roomID,
                date: LibrarySeatDateFormatter.string(from: targetDate),
                begin: begin,
                end: end
            )
            guard revision == seatQueryRevision,
                  selectedBuildingID == buildingID, selectedRoomID == roomID else { return }
            // 当天没有可选座位时自动切到下一天并重新查询。
            if !Self.hasAvailableSeat(result),
               let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: targetDate) {
                let nextResult = try await library.searchSeats(
                    roomId: roomID,
                    date: LibrarySeatDateFormatter.string(from: nextDay),
                    begin: begin,
                    end: end
                )
                guard revision == seatQueryRevision,
                      selectedBuildingID == buildingID, selectedRoomID == roomID else { return }
                selectedDate = nextDay
                result = nextResult
            }
            seats = result
        } catch {
            guard revision == seatQueryRevision else { return }
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 是否存在可预约（启用且空闲）的座位。
    private static func hasAvailableSeat(_ seats: [LibrarySeat]) -> Bool {
        seats.contains { $0.enabled && statusText($0) == "FREE" }
    }

    @MainActor
    private func selectSeat(_ seat: LibrarySeat) {
        pendingSeat = seat
        selectedSeat = IdentifiableSeat(seat: seat)
        seatStartTimes = []
        seatEndTimes = []
        selectedStartID = nil
        selectedEndID = nil
        // 详情页内的开关只作为草稿；若已有同座位、同日的定时计划则回显为开启。
        let existingPlan = LibrarySeatAutomationStore.plan(for: seatUsername)
        timedReservationEnabled = existingPlan.map { $0.seatId == seat.id && $0.date == dateString } ?? false
        Task { await loadTimes(for: seat) }
    }

    @MainActor
    private func loadTimes(for seat: LibrarySeat) async {
        guard let library = await ensureSession() else { return }
        do {
            seatStartTimes = try await library.getStartTimes(seatId: seat.id, date: dateString)
            if let first = seatStartTimes.first {
                selectedStartID = first.id
                await loadEndTimes(for: seat, start: first.id)
            }
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadEndTimes(for seat: LibrarySeat, start: Int) async {
        guard let library = await ensureSession() else { return }
        do {
            // 结束时段必须晚于开始时段，过滤掉服务端可能返回的 <= start 的项。
            seatEndTimes = try await library.getEndTimes(seatId: seat.id, date: dateString, start: start)
                .filter { $0.id > start }
            selectedEndID = seatEndTimes.first?.id
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadCaptcha() async {
        guard let library = await ensureSession() else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            captchaChallenge = try await library.getCaptchaChallenge()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 验证码弹窗内「换一张」：只拉取新挑战交给弹窗刷新，不改动已呈现的 sheet item，
    /// 避免弹窗被关闭重建后残留上一张的选中状态。
    @MainActor
    private func refreshCaptcha() async -> LibraryCaptchaChallenge? {
        guard let library = await ensureSession() else { return nil }
        do {
            return try await library.getCaptchaChallenge()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
            return nil
        }
    }

    @MainActor
    private func confirmCaptcha(_ challenge: LibraryCaptchaChallenge, points: [LibraryCaptchaPoint]) async {
        guard let seat = pendingSeat else { return }
        guard let library = await ensureSession() else { return }
        let start = selectedStartID ?? beginMinutes
        let end = selectedEndID ?? endMinutes
        guard end > start else {
            errorMessage = LibrarySeatFeatureError.timeRangeInvalid.localizedDescription
            return
        }
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusy = false }
        do {
            let authID = try await library.verifyCaptcha(challenge: challenge, points: points)
            _ = try await library.reserveSeat(
                seatId: seat.id,
                date: dateString,
                startTime: start,
                endTime: end,
                authId: authID
            )
            captchaChallenge = nil
            pendingSeat = nil
            await loadReservations()
            showReserveSuccessAlert = true
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func cancel(_ reservation: LibraryReservation) async {
        guard let library = await ensureSession() else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await library.cancelReservation(id: reservation.id)
            infoMessage = "library.seat.cancel.success".localized
            await loadReservations()
            triggerWaitingTimedPlanIfNeeded(cancelledID: reservation.id)
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadReservations() async {
        guard let library = await ensureSession() else { return }
        do {
            reservations = try await library.getReservations()
            await syncReservationNotifications()
            persistSnapshot()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 一键续约：为进行中的预约自动挑选同一座位、紧接原时段的下一个可预约时段。
    /// 座位系统预约必须完成点选验证码，因此该操作会自动选好座位与时段并打开验证码确认。
    @MainActor
    private func renew(_ reservation: LibraryReservation) async {
        guard let library = await ensureSession() else { return }
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusy = false }
        do {
            let room = try await resolveRoom(for: reservation.location, library: library)
            var targetDate = Self.renewalDate(for: reservation.onDate)
            let originalEnd = Self.minutes(fromTime: reservation.end ?? "") ?? 0
            var start = max(originalEnd, Self.minutes(from: Date()) + 15)
            if start >= Self.closingMinutes {
                targetDate = Calendar.current.date(
                    byAdding: .day,
                    value: 1,
                    to: Calendar.current.startOfDay(for: Date())
                ) ?? Date()
                start = Self.openingMinutes
                infoMessage = "library.seat.renew.next_day".localized
            }
            let date = LibrarySeatDateFormatter.string(from: targetDate)
            let seat = try await resolveRenewalSeat(
                library: library,
                room: room,
                date: date,
                start: start,
                seatNumber: Self.lastNumber(in: reservation.location ?? "")
            )
            let end = try await resolveRenewalEnd(library: library, seat: seat, date: date, start: start)
            await presentRenewalCaptcha(seat: seat, date: date, start: start, end: end)
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 根据预约地点文本（如「…X4楼学习空间（四）284号」）匹配阅览室。
    private func resolveRoom(for location: String?, library: LibrarySeatApplication) async throws -> LibraryRoom {
        if rooms.isEmpty { rooms = try await library.getRooms() }
        guard let location,
              let matched = rooms
                .filter({ !$0.name.isEmpty && location.contains($0.name) })
                .max(by: { $0.name.count < $1.name.count }) else {
            throw LibrarySeatFeatureError.roomNotFound
        }
        return matched
    }

    /// 在目标日期、目标时段中查找同座位号的可用座位。
    private func resolveRenewalSeat(
        library: LibrarySeatApplication,
        room: LibraryRoom,
        date: String,
        start: Int,
        seatNumber: Int?
    ) async throws -> LibrarySeat {
        guard let seatNumber else { throw LibrarySeatFeatureError.seatUnavailable }
        let candidates = try await library.searchSeats(
            roomId: room.id,
            date: date,
            begin: start,
            end: min(start + 720, Self.closingMinutes)
        )
        guard let seat = candidates.first(where: { Self.lastNumber(in: $0.name) == seatNumber }),
              seat.enabled,
              seat.status.uppercased() == "FREE" else {
            throw LibrarySeatFeatureError.seatUnavailable
        }
        return seat
    }

    /// 选择该座位在目标开始时间之后允许的最晚结束时间，尽量延长续约时长。
    private func resolveRenewalEnd(
        library: LibrarySeatApplication,
        seat: LibrarySeat,
        date: String,
        start: Int
    ) async throws -> Int {
        let times = try await library.getEndTimes(seatId: seat.id, date: date, start: start)
        guard let end = times.map(\.id).filter({ $0 > start }).max() else {
            throw LibrarySeatFeatureError.noTimeSlot
        }
        return end
    }

    /// 设置续约上下文并进入点选验证码确认流程。
    @MainActor
    private func presentRenewalCaptcha(seat: LibrarySeat, date: String, start: Int, end: Int) async {
        pendingSeat = seat
        selectedDate = Self.dateOnly(from: date) ?? Date()
        selectedStartID = start
        selectedEndID = end
        beginDate = Self.timeDate(hour: start / 60, minute: start % 60)
        endDate = Self.timeDate(hour: end / 60, minute: end % 60)
        if infoMessage == nil {
            infoMessage = "library.seat.renew.pending".localized
        }
        await loadCaptcha()
    }

    // MARK: - Helpers

    private static let openingMinutes = 8 * 60
    private static let closingMinutes = 22 * 60

    nonisolated static func isActiveReservation(_ reservation: LibraryReservation) -> Bool {
        guard let status = reservation.status?.uppercased() else { return true }
        return ["CHECK_IN", "AWAY", "RESERVE", "RESERVED", "WAIT"].contains(status)
    }

    private static func timeDate(hour: Int, minute: Int) -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = minute
        components.second = 0
        return Calendar.current.date(from: components) ?? Date()
    }

    private static func minutes(from date: Date) -> Int {
        let calendar = Calendar.current
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    /// 从地点文本中取最后一个数字作为座位号（如「…284号」→ 284）。
    private static func lastNumber(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"\d+"#),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else {
            return nil
        }
        return Int((text as NSString).substring(with: match.range))
    }

    private static func dateOnly(from string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: string)
    }

    private static func minutes(fromTime string: String) -> Int? {
        let parts = string.split(separator: ":").map(String.init)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return hour * 60 + minute
    }

    /// 预约日期早于今天时，续约从今天开始。
    private static func renewalDate(for string: String) -> Date {
        guard let date = dateOnly(from: string) else { return Date() }
        return date < Calendar.current.startOfDay(for: Date())
            ? Calendar.current.startOfDay(for: Date())
            : date
    }

    private static func statusText(_ seat: LibrarySeat) -> String {
        seat.status.uppercased()
    }

    /// 预约状态代码（`stat`）转本地化文案，未知代码原样展示。
    static func reservationStatusText(_ status: String?) -> String {
        guard let status, !status.isEmpty else { return "" }
        switch status.uppercased() {
        case "CHECK_IN": return "library.seat.reservation_status.check_in".localized
        case "COMPLETE": return "library.seat.reservation_status.complete".localized
        case "STOP": return "library.seat.reservation_status.stop".localized
        case "CANCEL", "CANCELLED": return "library.seat.reservation_status.cancel".localized
        case "AWAY": return "library.seat.reservation_status.away".localized
        case "RESERVE", "RESERVED", "WAIT": return "library.seat.reservation_status.reserve".localized
        default: return status
        }
    }

    static func reservationStatusColor(_ status: String?) -> Color {
        switch status?.uppercased() {
        case "CHECK_IN": return .green
        case "AWAY", "RESERVE", "RESERVED", "WAIT": return .orange
        default: return .secondary
        }
    }

    /// 仅进行中的预约允许取消，历史记录（已完成 / 已结束）不显示取消按钮。
    private static func canCancel(_ reservation: LibraryReservation) -> Bool {
        guard let status = reservation.status?.uppercased() else { return true }
        return ["CHECK_IN", "AWAY", "RESERVE", "RESERVED", "WAIT"].contains(status)
    }

    private static func statusColor(_ seat: LibrarySeat) -> Color {
        switch seat.status.uppercased() {
        case "FREE": return .green
        case "USED", "OCCUPIED", "CHECKED": return .orange
        default: return .secondary
        }
    }
}

/// 账号菜单背景：兼容设备使用玻璃效果，旧系统退回超薄材质。
private struct LibrarySeatProfileMenuBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if os(visionOS)
        content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        #else
        if #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        }
        #endif
    }
}

#Preview {
    LibrarySeatView()
        .environment(AppSettings())
}
