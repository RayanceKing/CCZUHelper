import SwiftUI
import CCZUKit

struct ElectricityLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var canLogin: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    @ViewBuilder
    private var loginButton: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Button(action: login) {
                loginButtonLabel
            }
                .disabled(!canLogin || isLoading)
                #if os(visionOS)
                .buttonStyle(.borderedProminent)
                #else
                .buttonStyle(.glassProminent)
                #endif
                .controlSize(.large)
                .buttonBorderShape(.automatic)
        } else {
            Button(action: login) {
                loginButtonLabel
            }
                .disabled(!canLogin || isLoading)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .buttonBorderShape(.automatic)
        }
    }

    private var loginButtonLabel: some View {
        HStack {
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
            } else {
                Text("login.button".localized)
            }
        }
        .frame(maxWidth: .infinity)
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

                        Text("electricity.card_login_title".localized)
                            .font(.title)
                            .fontWeight(.bold)

                        Text("electricity.card_login_hint".localized)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Section {
                    TextField("login.username.placeholder".localized, text: $username)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS) || os(tvOS) || os(visionOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .disabled(isLoading)

                    SecureField("login.password.placeholder".localized, text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .disabled(isLoading)
                        .onSubmit(login)
                }

                Section {
                    loginButton
                    .listRowBackground(Color.clear)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("electricity.card_login_title".localized)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                        .disabled(isLoading)
                }
            }
            .onAppear(perform: prepareCredentials)
        }
    }

    private func prepareCredentials() {
        guard username.isEmpty else { return }
        let session = ElectricityCampusCardSession.shared
        let savedUsername = session.savedUsername ?? settings.username
        guard let savedUsername else { return }
        username = savedUsername
        password = session.savedPassword(for: savedUsername)
            ?? KeychainHelper.read(service: KeychainServices.localKeychain, account: savedUsername)
            ?? ""
    }

    private func login() {
        guard canLogin, !isLoading else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                _ = try await ElectricityCampusCardSession.shared.login(
                    username: username,
                    password: password
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}
