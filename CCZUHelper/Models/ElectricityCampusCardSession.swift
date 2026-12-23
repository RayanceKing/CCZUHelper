import Foundation
import Observation
import CCZUKit

enum ElectricityCampusCardSessionError: LocalizedError {
    case missingCredentials
    case credentialsCouldNotBeSaved
    case optionNotFound(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "electricity.error_not_logged_in".localized
        case .credentialsCouldNotBeSaved:
            return "electricity.login_save_failed".localized
        case .optionNotFound(let name):
            return "electricity.location_not_found".localized(with: name)
        }
    }
}

@MainActor
@Observable
final class ElectricityCampusCardSession {
    static let shared = ElectricityCampusCardSession()

    private enum FeeItem {
        static let westTaihu = 429
        static let westTaihuDistricts = 411
        static let wujin = 428
        static let ordered = [westTaihu, westTaihuDistricts, wujin]
    }

    private let usernameKey = "electricity_campus_card_username"
    private var application: CampusCardApplication?
    private var feeItemIDsByCampusValue: [String: Int] = [:]

    var savedUsername: String? {
        UserDefaults.standard.string(forKey: usernameKey)
    }

    private init() {}

    var hasSavedCredentials: Bool {
        guard let username = savedUsername else { return false }
        return KeychainHelper.read(service: KeychainServices.electricityKeychain, account: username) != nil
    }

    func savedPassword(for username: String) -> String? {
        KeychainHelper.read(service: KeychainServices.electricityKeychain, account: username)
    }

    func login(username: String, password: String) async throws -> CampusCardUser {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty else {
            throw ElectricityCampusCardSessionError.missingCredentials
        }

        let client = DefaultHTTPClient(username: username, password: password)
        let app = CampusCardApplication(client: client)
        let user = try await app.login(password: password)

        guard KeychainHelper.save(
            service: KeychainServices.electricityKeychain,
            account: username,
            password: password
        ) else {
            throw ElectricityCampusCardSessionError.credentialsCouldNotBeSaved
        }

        if let previousUsername = savedUsername, previousUsername != username {
            KeychainHelper.delete(service: KeychainServices.electricityKeychain, account: previousUsername)
        }
        UserDefaults.standard.set(username, forKey: usernameKey)
        application = app
        return user
    }

    func restoreLogin() async throws {
        guard let username = UserDefaults.standard.string(forKey: usernameKey),
              let password = KeychainHelper.read(
                service: KeychainServices.electricityKeychain,
                account: username
              ) else {
            throw ElectricityCampusCardSessionError.missingCredentials
        }
        _ = try await login(username: username, password: password)
    }

    func ensureLogin() async throws {
        _ = try await authenticatedApplication()
    }

    func getAreas() async throws -> [CampusFeeOption] {
        let app = try await authenticatedApplication()
        var areas: [CampusFeeOption] = []
        var feeItemIDsByCampusValue: [String: Int] = [:]

        for feeItemID in FeeItem.ordered {
            let options = try await app.getFeeOptions(feeItemID: feeItemID, level: 0)
            areas.append(contentsOf: options)
            for option in options {
                feeItemIDsByCampusValue[option.value] = feeItemID
            }
        }

        self.feeItemIDsByCampusValue = feeItemIDsByCampusValue
        return areas
    }

    func getBuildings(for campus: CampusFeeOption) async throws -> [CampusFeeOption] {
        let app = try await authenticatedApplication()
        guard let feeItemID = feeItemIDsByCampusValue[campus.value] else {
            throw ElectricityCampusCardSessionError.optionNotFound(campus.name)
        }
        let buildings = try await app.getFeeOptions(
            feeItemID: feeItemID,
            level: 1,
            campus: campus
        )
        return buildings.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func getRooms(for campus: CampusFeeOption, building: CampusFeeOption) async throws -> [CampusFeeOption] {
        let app = try await authenticatedApplication()
        guard let feeItemID = feeItemIDsByCampusValue[campus.value] else {
            throw ElectricityCampusCardSessionError.optionNotFound(campus.name)
        }
        return try await app.getFeeOptions(
            feeItemID: feeItemID,
            level: 2,
            campus: campus,
            building: building
        )
    }

    func queryElectricity(for config: ElectricityConfig) async throws -> Double? {
        let app = try await authenticatedApplication()
        let campuses = try await getAreas()
        guard let campus = match(
            options: campuses,
            storedValue: config.areaId,
            storedName: config.areaName
        ) else {
            throw ElectricityCampusCardSessionError.optionNotFound(config.areaName)
        }

        guard let feeItemID = feeItemIDsByCampusValue[campus.value] else {
            throw ElectricityCampusCardSessionError.optionNotFound(config.areaName)
        }
        let buildings = try await app.getFeeOptions(
            feeItemID: feeItemID,
            level: 1,
            campus: campus
        )
        guard let building = match(
            options: buildings,
            storedValue: config.buildingId,
            storedName: config.buildingName
        ) else {
            throw ElectricityCampusCardSessionError.optionNotFound(config.buildingName)
        }

        let rooms = try await app.getFeeOptions(
            feeItemID: feeItemID,
            level: 2,
            campus: campus,
            building: building
        )
        guard let room = match(options: rooms, storedValue: config.roomId, storedName: config.roomId) else {
            throw ElectricityCampusCardSessionError.optionNotFound(config.roomId)
        }

        let result = try await app.queryElectricity(
            feeItemID: feeItemID,
            campus: campus,
            building: building,
            room: room
        )
        guard let remainingElectricity = result.remainingElectricity else { return nil }
        return Double(remainingElectricity)
    }

    private func authenticatedApplication() async throws -> CampusCardApplication {
        if let application { return application }
        try await restoreLogin()
        guard let application else {
            throw ElectricityCampusCardSessionError.missingCredentials
        }
        return application
    }

    private func match(
        options: [CampusFeeOption],
        storedValue: String,
        storedName: String
    ) -> CampusFeeOption? {
        options.first { $0.value == storedValue }
            ?? options.first { $0.name == storedName }
            ?? options.first { $0.value.split(separator: "&").map(String.init).contains(storedValue) }
    }
}
