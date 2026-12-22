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
    @State private var seatPassword = ""

    @State private var library: LibrarySeatApplication?
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    @State private var tab: Tab = .reserve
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
    @State private var pendingSeat: LibrarySeat?
    @State private var captchaChallenge: LibraryCaptchaChallenge?

    @State private var reservations: [LibraryReservation] = []
    @State private var showLogoutConfirmation = false

    private enum Tab: String, CaseIterable {
        case reserve
        case reservations
    }

    private struct IdentifiableSeat: Identifiable {
        let seat: LibrarySeat
        var id: Int { seat.id }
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

    var body: some View {
        NavigationStack {
            List {
                if library == nil {
                    loginSection
                } else {
                    tabPicker
                    if tab == .reserve {
                        reserveSection
                    } else {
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
                if let errorMessage {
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
            .navigationTitle("library.seat.title".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if !serviceEmbeddedNavigation {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("common.close".localized) { dismiss() }
                    }
                }
                if library != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await refreshAll() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(isBusy)
                    }
                }
            }
            .overlay {
                if isBusy {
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
            .task {
                if seatUsername.isEmpty { seatUsername = settings.username ?? "" }
                if !seatUsername.isEmpty, seatPassword.isEmpty {
                    seatPassword = KeychainHelper.read(
                        service: KeychainServices.librarySeatKeychain,
                        account: seatUsername
                    ) ?? ""
                }
                await login()
            }
        }
    }

    // MARK: - Sections

    private var loginSection: some View {
        Section("library.seat.account".localized) {
            Text("library.seat.login_hint".localized)
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("library.seat.username".localized, text: $seatUsername)
                #if os(iOS) || os(tvOS) || os(visionOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            SecureField("library.seat.password".localized, text: $seatPassword)
            Button {
                Task { await login() }
            } label: {
                HStack {
                    Spacer()
                    Text("library.seat.login".localized)
                    Spacer()
                }
            }
            .disabled(isBusy || seatUsername.isEmpty || seatPassword.isEmpty)
        }
    }

    private var tabPicker: some View {
        Picker("library.seat.tab".localized, selection: $tab) {
            Text("library.seat.tab.reserve".localized).tag(Tab.reserve)
            Text("library.seat.tab.reservations".localized).tag(Tab.reservations)
        }
        .pickerStyle(.segmented)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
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
                        // 结束时间不能早于（或等于）开始时间，自动顺延 1 小时
                        if endDate <= newValue {
                            endDate = newValue.addingTimeInterval(3600)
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

    @ViewBuilder
    private func seatDetailSheet(_ item: IdentifiableSeat) -> some View {
        let seat = item.seat
        NavigationStack {
            List {
                Section {
                    Text("\(seat.name) · \(seat.roomName ?? "")")
                        .font(.headline)
                    LabeledContent("library.seat.status".localized, value: LibrarySeatView.statusText(seat))
                    if seat.window { LabeledContent("library.seat.window".localized, value: "✓") }
                    if seat.power { LabeledContent("library.seat.power".localized, value: "✓") }
                    if seat.computer { LabeledContent("library.seat.computer".localized, value: "✓") }
                }

                Section("library.seat.time".localized) {
                    Picker("library.seat.start_time".localized, selection: $selectedStartID) {
                        Text("library.seat.select".localized).tag(nil as Int?)
                        ForEach(seatStartTimes) { time in
                            Text(time.value).tag(time.id as Int?)
                        }
                    }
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

                    Button {
                        selectedSeat = nil
                        Task { await loadCaptcha() }
                    } label: {
                        HStack {
                            Spacer()
                            Text("library.seat.reserve".localized)
                            Spacer()
                        }
                    }
                    .disabled(isBusy)
                }
            }
            .navigationTitle("library.seat.seat_detail".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.close".localized) { selectedSeat = nil }
                }
            }
        }
    }

    @ViewBuilder
    private var reservationsSection: some View {
        if let user = library?.user, !user.name.isEmpty || !user.username.isEmpty {
            Section {
                LabeledContent(
                    "library.seat.current_user".localized,
                    value: user.name.isEmpty ? user.username : user.name
                )
            }
        }

        if !reservations.isEmpty && !reservations.contains(where: LibrarySeatView.isActiveReservation) {
            Section {
                Button {
                    Task { await smartRenew() }
                } label: {
                    HStack {
                        Spacer()
                        Label("library.seat.renew.smart".localized, systemImage: "sparkles")
                        Spacer()
                    }
                }
                .disabled(isBusy)
            }
        }

        Section("library.seat.reservations".localized) {
            if reservations.isEmpty {
                Text("library.seat.no_reservations".localized)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(reservations, id: \.id) { reservation in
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
                        HStack(spacing: 16) {
                            if LibrarySeatView.canCancel(reservation) {
                                Button {
                                    Task { await renew(reservation) }
                                } label: {
                                    Label("library.seat.renew".localized, systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption)
                                }
                                .disabled(isBusy)

                                Button(role: .destructive) {
                                    Task { await cancel(reservation) }
                                } label: {
                                    Text("library.seat.cancel".localized)
                                        .font(.caption)
                                }
                                .disabled(isBusy)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }

        Section {
            Button(role: .destructive) {
                showLogoutConfirmation = true
            } label: {
                HStack {
                    Spacer()
                    Text("library.seat.logout".localized)
                    Spacer()
                }
            }
            .disabled(isBusy)
        }
    }

    /// 退出座位系统登录态：清空内存会话、已存密码与页面数据，回到登录表单。
    @MainActor
    private func logout() {
        let account = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty {
            _ = KeychainHelper.delete(
                service: KeychainServices.librarySeatKeychain,
                account: account
            )
        }
        seatPassword = ""
        library = nil
        tab = .reserve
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
        infoMessage = nil
        errorMessage = nil
        Task {
            await NotificationHelper.removeAllLibrarySeatNotifications()
            NotificationHelper.clearLibrarySeatReservationsCache()
        }
    }

    // MARK: - Actions

    @MainActor
    private func login() async {
        guard library == nil else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let username = seatUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let password = seatPassword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !username.isEmpty, !password.isEmpty else {
                throw LibrarySeatFeatureError.credentialsMissing
            }
            // CCZUKit 新版为座位系统保留独立客户端 / Cookie 会话，不能复用教务登录态。
            let app = LibrarySeatApplication(username: username, password: password, requestSigner: LibrarySeatSigner.forSDK)
            _ = try await app.login()
            KeychainHelper.save(
                service: KeychainServices.librarySeatKeychain,
                account: username,
                password: password,
                synchronizable: true
            )
            seatUsername = username
            library = app
            await loadMetadata()
            await loadReservations()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func refreshAll() async {
        guard let library else { return }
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
            if selectedBuildingID == nil { selectedBuildingID = buildings.first?.id }
            if selectedRoomID == nil { selectedRoomID = filteredRooms.first?.id }
            await syncReservationNotifications()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 预约数据更新后同步缓存与本地提醒。
    @MainActor
    private func syncReservationNotifications() async {
        NotificationHelper.cacheLibrarySeatReservations(reservations)
        await NotificationHelper.scheduleLibrarySeatNotifications(reservations: reservations, settings: settings)
    }

    @MainActor
    private func loadMetadata() async {
        await refreshAll()
    }

    @MainActor
    private func searchSeats() async {
        guard let library, let roomID = selectedRoomID else { return }
        guard endMinutes > beginMinutes else {
            errorMessage = LibrarySeatFeatureError.timeRangeInvalid.localizedDescription
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            seats = try await library.searchSeats(
                roomId: roomID,
                date: dateString,
                begin: beginMinutes,
                end: endMinutes
            )
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func selectSeat(_ seat: LibrarySeat) {
        pendingSeat = seat
        selectedSeat = IdentifiableSeat(seat: seat)
        seatStartTimes = []
        seatEndTimes = []
        selectedStartID = nil
        selectedEndID = nil
        Task { await loadTimes(for: seat) }
    }

    @MainActor
    private func loadTimes(for seat: LibrarySeat) async {
        guard let library else { return }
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
        guard let library else { return }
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
        guard let library else { return }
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
        guard let library else { return nil }
        do {
            return try await library.getCaptchaChallenge()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
            return nil
        }
    }

    @MainActor
    private func confirmCaptcha(_ challenge: LibraryCaptchaChallenge, points: [LibraryCaptchaPoint]) async {
        guard let library, let seat = pendingSeat else { return }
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
            infoMessage = "library.seat.reserve.success".localized
            captchaChallenge = nil
            pendingSeat = nil
            await loadReservations()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func cancel(_ reservation: LibraryReservation) async {
        guard let library else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await library.cancelReservation(id: reservation.id)
            infoMessage = "library.seat.cancel.success".localized
            await loadReservations()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadReservations() async {
        guard let library else { return }
        do {
            reservations = try await library.getReservations()
            await syncReservationNotifications()
        } catch {
            errorMessage = TeachingErrorPresentation.message(for: error) ?? error.localizedDescription
        }
    }

    /// 一键续约：为进行中的预约自动挑选同一座位、紧接原时段的下一个可预约时段。
    /// 座位系统预约必须完成点选验证码，因此该操作会自动选好座位与时段并打开验证码确认。
    @MainActor
    private func renew(_ reservation: LibraryReservation) async {
        guard let library else { return }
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

    /// 无进行中预约时，从历史记录中统计最常用座位并为其挑选下一个可用时段。
    @MainActor
    private func smartRenew() async {
        guard let library else { return }
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusy = false }
        do {
            var usage: [Int: Int] = [:]
            for reservation in reservations {
                if let number = Self.lastNumber(in: reservation.location ?? "") {
                    usage[number, default: 0] += 1
                }
            }
            guard let seatNumber = usage.max(by: { $0.value < $1.value })?.key,
                  let mostUsed = reservations.first(where: { Self.lastNumber(in: $0.location ?? "") == seatNumber }) else {
                throw LibrarySeatFeatureError.seatUnavailable
            }
            let room = try await resolveRoom(for: mostUsed.location, library: library)

            let now = Date()
            var start = ((Self.minutes(from: now) + 19) / 5) * 5
            var targetDate = now
            if start >= Self.closingMinutes {
                targetDate = Calendar.current.date(
                    byAdding: .day,
                    value: 1,
                    to: Calendar.current.startOfDay(for: now)
                ) ?? now
                start = Self.openingMinutes
                infoMessage = "library.seat.renew.next_day".localized
            }
            let date = LibrarySeatDateFormatter.string(from: targetDate)
            let seat = try await resolveRenewalSeat(
                library: library,
                room: room,
                date: date,
                start: start,
                seatNumber: seatNumber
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

    nonisolated private static func isActiveReservation(_ reservation: LibraryReservation) -> Bool {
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
    private static func reservationStatusText(_ status: String?) -> String {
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

    private static func reservationStatusColor(_ status: String?) -> Color {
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

#Preview {
    LibrarySeatView()
        .environment(AppSettings())
}
