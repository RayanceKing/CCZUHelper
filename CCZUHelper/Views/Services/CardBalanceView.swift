//
//  CardBalanceView.swift
//  CCZUHelper
//
//  一卡通余额：展示余额 / 本月消费 / 总资产，并支持设定余额不足提醒额度。
//

import SwiftUI
import CCZUKit

struct CardBalanceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.serviceEmbeddedNavigation) private var serviceEmbeddedNavigation
    @Environment(AppSettings.self) private var settings

    @State private var balance: CardBalance?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var lastUpdated: Date?
    @State private var loadedAccount: String?

    @AppStorage("enableCardBalanceReminder") private var reminderEnabled = false
    @AppStorage("cardBalanceReminderThreshold") private var reminderThreshold = 20.0

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && balance == nil {
                    ProgressView("common.loading".localized)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = errorMessage, balance == nil {
                    TeachingErrorPage(title: "card_balance.loading_failed".localized, message: error) {
                        Task { await loadBalance() }
                    }
                } else {
                    balanceContent
                }
            }
            .teachingRefreshError(errorMessage, hasCachedData: balance != nil, isLoading: isLoading) {
                Task { await loadBalance() }
            }
            .navigationTitle("services.card_balance".localized)
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if !serviceEmbeddedNavigation {
                    ToolbarItem(placement: .cancellationAction) {
                        if #available(iOS 26.0, macOS 26.0, visionOS 2, *) {
                            Button(role: .cancel) { dismiss() }
                        } else {
                            Button("common.close".localized) { dismiss() }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await loadBalance() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("common.refresh".localized)
                }
            }
            .task(id: settings.username) {
                await loadCachedThenRefresh()
            }
        }
    }

    private var balanceContent: some View {
        List {
            if let balance {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("card_balance.current_balance".localized)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(currency(balance.balance))
                                .font(.system(size: 42, weight: .bold, design: .rounded))
                                .foregroundStyle(balanceColor(balance.balance))
                                .contentTransition(.numericText())
                        }

                        HStack(spacing: 12) {
                            statCard(
                                title: "card_balance.monthly_consumption".localized,
                                value: currency(balance.monthlyConsumption)
                            )
                            statCard(
                                title: "card_balance.total_assets".localized,
                                value: currency(balance.totalAssets)
                            )
                        }

                        if let lastUpdated {
                            Text("card_balance.updated_at".localized(
                                with: lastUpdated.formatted(date: .abbreviated, time: .shortened)
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            Section {
                Toggle("card_balance.reminder.enable".localized, isOn: $reminderEnabled)
                    .onChange(of: reminderEnabled) { _, isOn in
                        handleReminderToggle(isOn)
                    }

                if reminderEnabled {
                    HStack {
                        Text("card_balance.reminder.threshold".localized)
                        Spacer()
                        Text("¥")
                            .foregroundStyle(.secondary)
                        TextField("20", value: $reminderThreshold, format: .number.precision(.fractionLength(0...2)))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .onChange(of: reminderThreshold) { _, newValue in
                                if newValue < 0 {
                                    reminderThreshold = 0
                                }
                            }
                    }
                }
            } header: {
                Text("card_balance.reminder.section".localized)
            } footer: {
                Text("card_balance.reminder.footer".localized)
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #else
        .listStyle(.insetGrouped)
        #endif
        .refreshable {
            await loadBalance()
        }
    }

    private func statCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.1))
        )
    }

    private func balanceColor(_ value: Double) -> Color {
        if reminderEnabled && reminderThreshold > 0 && value < reminderThreshold {
            return .red
        }
        return .primary
    }

    private func currency(_ value: Double) -> String {
        String(format: "¥%.2f", value)
    }

    @MainActor
    private func loadCachedThenRefresh() async {
        guard loadedAccount != settings.username else { return }
        loadedAccount = settings.username
        balance = nil
        lastUpdated = nil
        errorMessage = nil
        // 优先展示本地缓存，随后静默刷新
        if let cached = CardBalanceCacheStore.load(username: settings.username) {
            balance = cached.card
            lastUpdated = cached.updatedAt
        }
        await loadBalance()
    }

    @MainActor
    private func loadBalance() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let response = try await settings.fetchCardBalance()
            guard let card = response.message.first else {
                throw CCZUError.missingData("一卡通余额数据为空")
            }
            let now = Date()
            balance = card
            lastUpdated = now
            CardBalanceCacheStore.save(card: card, updatedAt: now, username: settings.username)
            await CardBalanceReminder.checkAndNotify(
                balance: card.balance,
                username: settings.username
            )
        } catch {
            if error is CancellationError { return }
            errorMessage = TeachingErrorPresentation.message(for: error) ?? "error.network_failed".localized
        }
    }

    private func handleReminderToggle(_ enabled: Bool) {
        guard enabled else { return }
        Task {
            await NotificationHelper.requestAuthorizationIfNeeded()
            if let balance {
                await CardBalanceReminder.checkAndNotify(
                    balance: balance.balance,
                    username: settings.username
                )
            }
        }
    }
}
