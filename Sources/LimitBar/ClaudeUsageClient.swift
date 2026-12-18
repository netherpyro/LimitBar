import Darwin
import Foundation

enum ClaudeAccountProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case main
    case alt

    var id: String { rawValue }

    var configDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(self == .main ? ".claude" : ".claude-alt")
    }

    var usageCredentialsFile: URL {
        ClaudeUsageCredentialLocation.url(profile: self)
    }

    var credentialName: String {
        self == .main ? "Claude Code" : "Claude Alt"
    }

    func pickerTitle(language: AppLanguage) -> String {
        switch self {
        case .main:
            language.text("Main", "Основной")
        case .alt:
            "Alt"
        }
    }

    var isConfigured: Bool {
        FileManager.default.fileExists(atPath: usageCredentialsFile.path)
    }

    static var available: [ClaudeAccountProfile] {
        let configured = allCases.filter(\.isConfigured)
        return configured.isEmpty ? [.main] : configured
    }
}

enum ClaudeUsageCredentialLocation {
    static func url(
        profile: ClaudeAccountProfile,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home.appendingPathComponent("Library/Application Support/LimitBar/Credentials")
            .appendingPathComponent("claude-\(profile.rawValue)-usage-oauth.json")
    }
}

struct ClaudeUsageClient: Sendable {
    private let endpoint = URL(
        string: "https://api.anthropic.com/api/oauth/usage?cedar_ember=1&skip_spend=1"
    )!
    private let profile: ClaudeAccountProfile
    private let credentials: ClaudeCredentialManager

    init(profile: ClaudeAccountProfile = .main) {
        self.profile = profile
        credentials = ClaudeCredentialManager(profile: profile)
    }

    func fetch() async throws -> ClaudeUsageResult {
        var token = try await credentials.accessToken()
        var (data, http) = try await requestUsage(with: token)
        if http.statusCode == 401 {
            token = try await credentials.refreshAccessToken()
            (data, http) = try await requestUsage(with: token)
        }

        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 {
                throw LimitBarError.notAuthenticated(profile.credentialName)
            }
            throw LimitBarError.http(
                http.statusCode,
                retryAfter: RetryAfterParser.delay(
                    from: http.value(forHTTPHeaderField: "Retry-After")
                )
            )
        }
        let result = try ClaudeUsageParser.parse(data)
        guard result.bankedResets?.isEmpty != false else { return result }
        let cachedResets = await Task.detached(priority: .utility) {
            ClaudeDesktopResetCacheReader.read(for: profile)
        }.value
        guard let cachedResets, !cachedResets.isEmpty else { return result }
        return ClaudeUsageResult(
            session: result.session,
            weekly: result.weekly,
            fable: result.fable,
            bankedResets: cachedResets
        )
    }

    private func requestUsage(
        with token: String
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/\(Self.claudeVersion())", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LimitBarError.malformedResponse("Claude HTTP response")
        }
        return (data, http)
    }

    private static func claudeVersion() -> String {
        guard let executable = executableURL()?.path else {
            return "2.1.0"
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--version"]
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let text = String(
                data: output.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            ) ?? ""
            return text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "2.1.0"
        } catch {
            return "2.1.0"
        }
    }

    static func executableURL() -> URL? {
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/bin/claude"),
            URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
            URL(fileURLWithPath: "/usr/local/bin/claude")
        ]
        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }
}

struct ClaudeUsageResult: Equatable, Sendable {
    let session: LimitValue?
    let weekly: LimitValue?
    let fable: LimitValue?
    let bankedResets: [ClaudeBankedReset]?
}

enum ClaudeUsageParser {
    static func parse(_ data: Data) throws -> ClaudeUsageResult {
        let response = try JSONDecoder.limitBar.decode(ClaudeUsageResponse.self, from: data)
        let session = response.limits.first { $0.kind == "session" }
        let weekly = response.limits.first { $0.kind == "weekly_all" }
        let fable = response.limits.first {
            $0.kind == "weekly_scoped"
                && ($0.scope?.model?.displayName.localizedCaseInsensitiveContains("fable") == true
                    || $0.scope?.model?.id.localizedCaseInsensitiveContains("fable") == true)
        }
        guard session != nil, weekly != nil else {
            throw LimitBarError.malformedResponse(
                "Claude session or weekly usage limit is missing"
            )
        }

        return ClaudeUsageResult(
            session: session?.limitValue,
            weekly: weekly?.limitValue,
            fable: fable?.limitValue,
            bankedResets: response.cedarEmber.map { inventory in
                inventory.grants
                    .flatMap { $0.bankedResets() }
                    .sorted(by: ClaudeBankedReset.expiryOrder)
            }
        )
    }
}

private struct ClaudeUsageResponse: Decodable {
    let limits: [ClaudeLimit]
    let cedarEmber: ClaudeResetInventory?

    enum CodingKeys: String, CodingKey {
        case limits
        case cedarEmber = "cedar_ember"
    }
}

private struct ClaudeResetInventory: Decodable {
    let grants: [ClaudeResetGrant]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        grants = try container.decodeIfPresent([ClaudeResetGrant].self, forKey: .grants) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case grants
    }
}

private struct ClaudeResetGrant: Decodable {
    let id: String
    let label: String
    let resetsLeft: Int
    let endsAt: Date?
    let clears: [String]
    let paused: Bool
    let type: String?
    let givesBackWeekly: Bool

    enum CodingKeys: String, CodingKey {
        case id, label, clears, paused, type
        case resetsLeft = "resets_left"
        case endsAt = "ends_at"
        case givesBackWeekly = "gives_back_weekly"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        resetsLeft = try container.decodeIfPresent(Int.self, forKey: .resetsLeft) ?? 0
        endsAt = try container.decodeIfPresent(Date.self, forKey: .endsAt)
        clears = try container.decodeIfPresent([String].self, forKey: .clears) ?? []
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        type = try container.decodeIfPresent(String.self, forKey: .type)
        givesBackWeekly = try container.decodeIfPresent(Bool.self, forKey: .givesBackWeekly) ?? false
    }

    func bankedResets() -> [ClaudeBankedReset] {
        guard !paused, resetsLeft > 0, let kind else { return [] }
        return (0..<resetsLeft).map { index in
            ClaudeBankedReset(
                id: "\(id)-\(index)",
                kind: kind,
                expiresAt: endsAt
            )
        }
    }

    private var kind: ClaudeBankedResetKind? {
        if givesBackWeekly || label.localizedCaseInsensitiveContains("fable") {
            return .fable
        }
        if type == "full"
            || clears.contains("seven_day")
            || label.localizedCaseInsensitiveContains("full")
        {
            return .full
        }
        return nil
    }
}

private extension ClaudeBankedReset {
    static func expiryOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        switch (lhs.expiresAt, rhs.expiresAt) {
        case let (left?, right?):
            left == right ? lhs.id < rhs.id : left < right
        case (.some, .none):
            true
        case (.none, .some):
            false
        case (.none, .none):
            lhs.id < rhs.id
        }
    }
}

private struct ClaudeLimit: Decodable {
    let kind: String
    let percent: Double
    let resetsAt: Date?
    let scope: ClaudeScope?

    var limitValue: LimitValue {
        LimitValue(usedPercent: percent, resetsAt: resetsAt)
    }

    enum CodingKeys: String, CodingKey {
        case kind, percent, scope
        case resetsAt = "resets_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        percent = try container.decodeFlexibleDouble(forKey: .percent)
        resetsAt = try container.decodeIfPresent(Date.self, forKey: .resetsAt)
        scope = try container.decodeIfPresent(ClaudeScope.self, forKey: .scope)
    }
}

private struct ClaudeScope: Decodable {
    let model: ClaudeModel?
}

private struct ClaudeModel: Decodable {
    let id: String
    let displayName: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
    }
}

private actor ClaudeCredentialManager {
    private static let refreshLeeway: TimeInterval = 60
    private let profile: ClaudeAccountProfile
    private let reader: ClaudeUsageCredentialsReader

    init(profile: ClaudeAccountProfile) {
        self.profile = profile
        reader = ClaudeUsageCredentialsReader(url: profile.usageCredentialsFile)
    }

    func accessToken() async throws -> String {
        let stored = try loadCredentials()
        if let expiresAt = stored.expiresAt,
           expiresAt <= Date().addingTimeInterval(Self.refreshLeeway) {
            return try await refresh(stored)
        }
        return stored.accessToken
    }

    func refreshAccessToken() async throws -> String {
        try await refresh(loadCredentials())
    }

    private func loadCredentials() throws -> ClaudeStoredCredentials {
        do {
            return try reader.load()
        } catch {
            throw LimitBarError.notAuthenticated(profile.credentialName)
        }
    }

    private func refresh(_ stored: ClaudeStoredCredentials) async throws -> String {
        let refreshed = try await ClaudeOAuthRefresher.refresh(
            refreshToken: stored.refreshToken
        )
        try reader.save(
            stored.updatedData(with: refreshed, now: Date())
        )
        return refreshed.accessToken
    }
}

enum ClaudeOAuthRefresher {
    private static let endpoint = URL(
        string: "https://platform.claude.com/v1/oauth/token"
    )!
    private static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"

    struct Response: Sendable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: TimeInterval
        let refreshTokenExpiresIn: TimeInterval?
    }

    static func refresh(refreshToken: String) async throws -> Response {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": clientID,
            ]
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LimitBarError.malformedResponse("Claude OAuth HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 400 || http.statusCode == 401 {
                throw LimitBarError.notAuthenticated("Claude Code")
            }
            throw LimitBarError.http(
                http.statusCode,
                retryAfter: RetryAfterParser.delay(
                    from: http.value(forHTTPHeaderField: "Retry-After")
                )
            )
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Response {
        struct Payload: Decodable {
            let accessToken: String
            let refreshToken: String?
            let expiresIn: TimeInterval
            let refreshTokenExpiresIn: TimeInterval?

            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case refreshToken = "refresh_token"
                case expiresIn = "expires_in"
                case refreshTokenExpiresIn = "refresh_token_expires_in"
            }
        }

        do {
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            return Response(
                accessToken: payload.accessToken,
                refreshToken: payload.refreshToken,
                expiresIn: payload.expiresIn,
                refreshTokenExpiresIn: payload.refreshTokenExpiresIn
            )
        } catch {
            throw LimitBarError.malformedResponse("Claude OAuth refresh payload")
        }
    }
}

struct ClaudeStoredCredentials: Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date?
    let data: Data

    func updatedData(
        with response: ClaudeOAuthRefresher.Response,
        now: Date
    ) throws -> Data {
        guard
            var root = try JSONSerialization.jsonObject(with: data)
                as? [String: Any],
            var oauth = root["claudeAiOauth"] as? [String: Any]
        else {
            throw LimitBarError.malformedResponse("Claude usage credentials")
        }
        oauth["accessToken"] = response.accessToken
        if let refreshToken = response.refreshToken {
            oauth["refreshToken"] = refreshToken
        }
        oauth["expiresAt"] =
            now.addingTimeInterval(response.expiresIn)
                .timeIntervalSince1970 * 1_000
        if let refreshTokenExpiresIn = response.refreshTokenExpiresIn {
            oauth["refreshTokenExpiresAt"] =
                now.addingTimeInterval(refreshTokenExpiresIn)
                    .timeIntervalSince1970 * 1_000
        }
        root["claudeAiOauth"] = oauth
        return try JSONSerialization.data(withJSONObject: root)
    }
}

struct ClaudeUsageCredentialsReader: Sendable {
    let url: URL

    func load() throws -> ClaudeStoredCredentials {
        try validateFile()
        let data = try Data(contentsOf: url)
        struct Credentials: Decodable {
            struct OAuth: Decodable {
                let accessToken: String
                let refreshToken: String
                let expiresAt: Double?
                let scopes: [String]
            }
            let claudeAiOauth: OAuth
        }
        let oauth = try JSONDecoder().decode(Credentials.self, from: data)
            .claudeAiOauth
        guard
            !oauth.accessToken.isEmpty,
            !oauth.refreshToken.isEmpty,
            oauth.scopes.contains("user:profile")
        else {
            throw CocoaError(.fileReadNoPermission)
        }
        return ClaudeStoredCredentials(
            accessToken: oauth.accessToken,
            refreshToken: oauth.refreshToken,
            expiresAt: oauth.expiresAt.map {
                Date(timeIntervalSince1970: $0 / 1_000)
            },
            data: data
        )
    }

    func save(_ data: Data) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: url.path
        )
    }

    private func validateFile() throws {
        let values = try url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        )
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileReadInvalidFileName)
        }

        let attributes = try FileManager.default.attributesOfItem(
            atPath: url.path
        )
        guard
            let owner = attributes[.ownerAccountID] as? NSNumber,
            owner.uint32Value == getuid(),
            let permissions = attributes[.posixPermissions] as? NSNumber,
            permissions.intValue & 0o777 == 0o600
        else {
            throw CocoaError(.fileReadNoPermission)
        }
    }
}

extension JSONDecoder {
    static var limitBar: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let withFractional = ISO8601DateFormatter()
            withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFractional.date(from: value) {
                return date
            }
            let standard = ISO8601DateFormatter()
            guard let date = standard.date(from: value) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date: \(value)"
                )
            }
            return date
        }
        return decoder
    }
}

extension KeyedDecodingContainer {
    func decodeFlexibleDouble(forKey key: Key) throws -> Double {
        if let value = try? decode(Double.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return Double(value)
        }
        if let value = try? decode(String.self, forKey: key), let number = Double(value) {
            return number
        }
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: self,
            debugDescription: "Expected a number"
        )
    }
}
