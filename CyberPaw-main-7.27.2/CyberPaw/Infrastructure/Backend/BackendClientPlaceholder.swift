import Foundation

nonisolated struct BackendClientConfiguration: Equatable, Sendable {
    var baseURL: URL
    var userID: UUID
    var bearerToken: String?

    init(baseURL: URL, userID: UUID, bearerToken: String? = nil) {
        self.baseURL = baseURL
        self.userID = userID
        self.bearerToken = bearerToken
    }

    static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> BackendClientConfiguration? {
        guard let rawURL = environment["CYBERPAW_BACKEND_BASE_URL"],
              let baseURL = URL(string: rawURL),
              let rawUserID = environment["CYBERPAW_BACKEND_USER_ID"],
              let userID = UUID(uuidString: rawUserID) else {
            return nil
        }
        return BackendClientConfiguration(
            baseURL: baseURL,
            userID: userID,
            bearerToken: environment["CYBERPAW_BACKEND_TOKEN"]
        )
    }

    func applyHeaders(to request: inout URLRequest) {
        request.setValue(userID.uuidString.lowercased(), forHTTPHeaderField: "X-CyberPaw-User-ID")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
    }
}
