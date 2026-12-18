import Foundation

enum ProviderConfiguration {
  static let cursorEnabled = false
}

enum Provider: String, Codable, Sendable {
  case codex
  case claude
}

enum ProviderIssueKind: String, Codable, Equatable, Sendable {
  case authentication
  case credentialAccess
  case offline
  case localClient
  case rateLimited
  case providerUnavailable
  case invalidResponse
  case unknown

  func title(language: AppLanguage) -> String {
    switch self {
    case .authentication:
      language.text("Authentication required", "Требуется авторизация")
    case .credentialAccess:
      language.text("Credentials are locked", "Учётные данные заблокированы")
    case .offline:
      language.text("No network connection", "Нет подключения к сети")
    case .localClient:
      language.text("Local client unavailable", "Локальный клиент недоступен")
    case .rateLimited:
      language.text("Provider request limited", "Запрос ограничен провайдером")
    case .providerUnavailable:
      language.text("Provider unavailable", "Провайдер недоступен")
    case .invalidResponse:
      language.text("Unexpected provider response", "Неожиданный ответ провайдера")
    case .unknown:
      language.text("Usage check failed", "Не удалось проверить лимиты")
    }
  }

  var systemImage: String {
    switch self {
    case .authentication: "person.crop.circle.badge.exclamationmark"
    case .credentialAccess: "lock.fill"
    case .offline: "wifi.slash"
    case .localClient: "terminal.fill"
    case .rateLimited: "hourglass"
    case .providerUnavailable: "exclamationmark.icloud"
    case .invalidResponse: "doc.questionmark"
    case .unknown: "exclamationmark.triangle"
    }
  }
}

enum OfficialServiceState: String, Codable, Equatable, Sendable {
  case operational
  case degraded
  case outage

  func title(language: AppLanguage) -> String {
    switch self {
    case .operational:
      language.text(
        "Official status: no incident reported",
        "Официальный статус: инцидент не объявлен"
      )
    case .degraded:
      language.text("Official status: degraded", "Официальный статус: деградация")
    case .outage:
      language.text("Official status: outage", "Официальный статус: сбой")
    }
  }

  func incidentTitle(language: AppLanguage) -> String? {
    switch self {
    case .operational:
      nil
    case .degraded:
      language.text("Degraded", "Деградация")
    case .outage:
      language.text("Outage", "Сбой")
    }
  }
}

enum ProviderStatusChangeDirection: Equatable, Sendable {
  case improved
  case worsened
}

enum ProviderStatusTransition {
  static func direction(
    from previous: OfficialServiceState,
    to current: OfficialServiceState
  ) -> ProviderStatusChangeDirection? {
    let previousSeverity = severity(of: previous)
    let currentSeverity = severity(of: current)
    guard previousSeverity != currentSeverity else { return nil }
    return currentSeverity > previousSeverity ? .worsened : .improved
  }

  private static func severity(of state: OfficialServiceState) -> Int {
    switch state {
    case .operational: 0
    case .degraded: 1
    case .outage: 2
    }
  }
}

struct ProviderIssue: Codable, Equatable, Sendable {
  let kind: ProviderIssueKind
  let detail: String
  let officialServiceState: OfficialServiceState?
}

enum NotificationAccessState: Equatable, Sendable {
  case unknown
  case enabled
  case denied
}

enum AutomaticPollingPolicy {
  static func shouldRun(isEnabled: Bool, isSystemSleeping: Bool) -> Bool {
    isEnabled && !isSystemSleeping
  }
}

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
  case english
  case russian

  var id: String { rawValue }

  func text(_ english: String, _ russian: String) -> String {
    self == .english ? english : russian
  }

  var title: String {
    switch self {
    case .english: "English"
    case .russian: "Русский"
    }
  }
}

enum LimitDisplayMode: String, CaseIterable, Identifiable, Sendable {
  case used
  case remaining

  var id: String { rawValue }

  func title(language: AppLanguage) -> String {
    switch self {
    case .used:
      language.text("Used", "Использовано")
    case .remaining:
      language.text("Remaining", "Остаток")
    }
  }
}

enum ForecastBucket: Hashable, Sendable {
  case codex
  case claude
  case fable
}

struct LimitValue: Codable, Equatable, Sendable {
  let usedPercent: Double
  let resetsAt: Date?

  var remainingPercent: Double {
    min(100, max(0, 100 - usedPercent))
  }
}

struct CodexResetCredit: Codable, Equatable, Identifiable, Sendable {
  let id: String
  let resetType: String
  let status: String
  let grantedAt: Date
  let expiresAt: Date
  let title: String
  let description: String

  enum CodingKeys: String, CodingKey {
    case id, status, title, description
    case resetType
    case grantedAt
    case expiresAt
    case resetTypeSnake = "reset_type"
    case grantedAtSnake = "granted_at"
    case expiresAtSnake = "expires_at"
  }

  init(
    id: String,
    resetType: String,
    status: String,
    grantedAt: Date,
    expiresAt: Date,
    title: String,
    description: String
  ) {
    self.id = id
    self.resetType = resetType
    self.status = status
    self.grantedAt = grantedAt
    self.expiresAt = expiresAt
    self.title = title
    self.description = description
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    resetType = try
      (try? container.decode(String.self, forKey: .resetType))
      ?? container.decode(String.self, forKey: .resetTypeSnake)
    status = try container.decode(String.self, forKey: .status)
    grantedAt = try Self.decodeDate(
      from: container,
      camelKey: .grantedAt,
      snakeKey: .grantedAtSnake
    )
    expiresAt = try Self.decodeDate(
      from: container,
      camelKey: .expiresAt,
      snakeKey: .expiresAtSnake
    )
    title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Full reset"
    description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(resetType, forKey: .resetType)
    try container.encode(status, forKey: .status)
    try container.encode(grantedAt.timeIntervalSince1970, forKey: .grantedAt)
    try container.encode(expiresAt.timeIntervalSince1970, forKey: .expiresAt)
    try container.encode(title, forKey: .title)
    try container.encode(description, forKey: .description)
  }

  private static func decodeDate(
    from container: KeyedDecodingContainer<CodingKeys>,
    camelKey: CodingKeys,
    snakeKey: CodingKeys
  ) throws -> Date {
    if let seconds = try? container.decode(Double.self, forKey: camelKey) {
      return Date(timeIntervalSince1970: seconds)
    }
    if let seconds = try? container.decode(Double.self, forKey: snakeKey) {
      return Date(timeIntervalSince1970: seconds)
    }
    if let date = try? container.decode(Date.self, forKey: camelKey) {
      return date
    }
    return try container.decode(Date.self, forKey: snakeKey)
  }
}

enum ClaudeBankedResetKind: String, Codable, Equatable, Sendable {
  case full
  case fable
}

struct ClaudeBankedReset: Codable, Equatable, Identifiable, Sendable {
  let id: String
  let kind: ClaudeBankedResetKind
  let expiresAt: Date?
}

struct CurrentUsage: Codable, Equatable, Sendable {
  var codexWeekly: LimitValue?
  var codexResetCredits: [CodexResetCredit] = []
  var claudeSession: LimitValue?
  var claudeWeekly: LimitValue?
  var claudeFable: LimitValue?
  var claudeBankedResets: [ClaudeBankedReset] = []
  var cursorModels: LimitValue?
  var cursorOtherModels: LimitValue?
  var refreshedAt: Date?
  var codexIssue: ProviderIssue?
  var claudeIssue: ProviderIssue?
  var cursorIssue: ProviderIssue?

  static let empty = CurrentUsage()
}

enum CodexResetKind: String, Codable, Equatable, Sendable {
  case gift
  case automatic
  case manual

  var marker: String {
    switch self {
    case .gift: "G"
    case .automatic: "A"
    case .manual: "M"
    }
  }
}

struct UsageSnapshot: Codable, Equatable, Identifiable, Sendable {
  let id: UUID
  let capturedAt: Date
  let origin: SnapshotOrigin?
  let codexResetKind: CodexResetKind?
  let claudeAccount: ClaudeAccountProfile?
  let codexWeeklyRemaining: Double?
  let claudeSessionRemaining: Double?
  let claudeWeeklyRemaining: Double?
  let claudeFableRemaining: Double?

  init(
    usage: CurrentUsage,
    capturedAt: Date = Date(),
    id: UUID = UUID(),
    origin: SnapshotOrigin? = nil,
    codexResetKind: CodexResetKind? = nil,
    claudeAccount: ClaudeAccountProfile = .main
  ) {
    self.id = id
    self.capturedAt = capturedAt
    self.origin = origin
    self.codexResetKind = codexResetKind
    self.claudeAccount = claudeAccount
    self.codexWeeklyRemaining = usage.codexWeekly?.remainingPercent
    self.claudeSessionRemaining = usage.claudeSession?.remainingPercent
    self.claudeWeeklyRemaining = usage.claudeWeekly?.remainingPercent
    self.claudeFableRemaining = usage.claudeFable?.remainingPercent
  }

  var hasValues: Bool {
    codexWeeklyRemaining != nil
      || claudeSessionRemaining != nil
      || claudeWeeklyRemaining != nil
      || claudeFableRemaining != nil
  }

  var effectiveClaudeAccount: ClaudeAccountProfile {
    claudeAccount ?? .main
  }

  func claudeSessionRemaining(
    for account: ClaudeAccountProfile
  ) -> Double? {
    effectiveClaudeAccount == account ? claudeSessionRemaining : nil
  }

  func claudeWeeklyRemaining(
    for account: ClaudeAccountProfile
  ) -> Double? {
    effectiveClaudeAccount == account ? claudeWeeklyRemaining : nil
  }

  func claudeFableRemaining(
    for account: ClaudeAccountProfile
  ) -> Double? {
    effectiveClaudeAccount == account ? claudeFableRemaining : nil
  }

}

struct SnapshotConsumption: Equatable, Sendable {
  var codexWeekly = 0.0
  var claudeSession = 0.0
  var claudeWeekly = 0.0
  var claudeFable = 0.0

  var hasActivity: Bool {
    [
      codexWeekly,
      claudeSession,
      claudeWeekly,
      claudeFable,
    ]
    .contains { $0 >= AdaptiveSnapshotPolicy.meaningfulChange }
  }

  static func + (
    lhs: SnapshotConsumption,
    rhs: SnapshotConsumption
  ) -> SnapshotConsumption {
    SnapshotConsumption(
      codexWeekly: lhs.codexWeekly + rhs.codexWeekly,
      claudeSession: lhs.claudeSession + rhs.claudeSession,
      claudeWeekly: lhs.claudeWeekly + rhs.claudeWeekly,
      claudeFable: lhs.claudeFable + rhs.claudeFable
    )
  }
}

struct SnapshotActivitySession: Equatable, Identifiable, Sendable {
  let startSnapshotID: UUID
  let endSnapshotID: UUID
  let startedAt: Date
  let endedAt: Date
  let startIsEstimated: Bool
  let consumption: SnapshotConsumption

  var id: UUID { endSnapshotID }
}

enum SnapshotSessionAnalyzer {
  static let defaultInactivityGap: TimeInterval = 2 * 60 * 60

  static func sessions(
    from snapshots: [UsageSnapshot],
    inactivityGap: TimeInterval = defaultInactivityGap
  ) -> [SnapshotActivitySession] {
    let chronological = snapshots.sorted { $0.capturedAt < $1.capturedAt }
    guard chronological.count >= 2 else { return [] }

    var sessions: [SnapshotActivitySession] = []
    var current: SnapshotActivitySession?

    for (previous, snapshot) in zip(
      chronological,
      chronological.dropFirst()
    ) {
      let consumption = consumption(from: previous, to: snapshot)
      guard consumption.hasActivity else { continue }

      let observationGap = snapshot.capturedAt.timeIntervalSince(
        previous.capturedAt
      )
      let startIsEstimated = observationGap > inactivityGap
      let eventStart = startIsEstimated ? snapshot : previous

      if let active = current,
        snapshot.capturedAt.timeIntervalSince(active.endedAt)
          <= inactivityGap
      {
        current = SnapshotActivitySession(
          startSnapshotID: active.startSnapshotID,
          endSnapshotID: snapshot.id,
          startedAt: active.startedAt,
          endedAt: snapshot.capturedAt,
          startIsEstimated: active.startIsEstimated,
          consumption: active.consumption + consumption
        )
      } else {
        if let current {
          sessions.append(current)
        }
        current = SnapshotActivitySession(
          startSnapshotID: eventStart.id,
          endSnapshotID: snapshot.id,
          startedAt: eventStart.capturedAt,
          endedAt: snapshot.capturedAt,
          startIsEstimated: startIsEstimated,
          consumption: consumption
        )
      }
    }

    if let current {
      sessions.append(current)
    }
    return sessions.sorted { $0.endedAt > $1.endedAt }
  }

  private static func consumption(
    from previous: UsageSnapshot,
    to current: UsageSnapshot
  ) -> SnapshotConsumption {
    let sameClaudeAccount =
      previous.effectiveClaudeAccount == current.effectiveClaudeAccount
    return SnapshotConsumption(
      codexWeekly: consumed(
        previous.codexWeeklyRemaining,
        current.codexWeeklyRemaining
      ),
      claudeSession: consumed(
        sameClaudeAccount ? previous.claudeSessionRemaining : nil,
        sameClaudeAccount ? current.claudeSessionRemaining : nil
      ),
      claudeWeekly: consumed(
        sameClaudeAccount ? previous.claudeWeeklyRemaining : nil,
        sameClaudeAccount ? current.claudeWeeklyRemaining : nil
      ),
      claudeFable: consumed(
        sameClaudeAccount ? previous.claudeFableRemaining : nil,
        sameClaudeAccount ? current.claudeFableRemaining : nil
      )
    )
  }

  private static func consumed(
    _ previousRemaining: Double?,
    _ currentRemaining: Double?
  ) -> Double {
    guard let previousRemaining, let currentRemaining else { return 0 }
    return max(0, previousRemaining - currentRemaining)
  }
}

enum SnapshotOrigin: String, Codable, Sendable {
  case automatic
  case manual
}

struct SnapshotDelta: Equatable, Sendable {
  let displayedChange: Double
  let isReset: Bool

  static func between(
    previousRemaining: Double?,
    currentRemaining: Double?,
    mode: LimitDisplayMode
  ) -> SnapshotDelta? {
    guard let previousRemaining, let currentRemaining else { return nil }
    let remainingChange = currentRemaining - previousRemaining
    return SnapshotDelta(
      displayedChange: mode == .remaining
        ? remainingChange
        : -remainingChange,
      isReset: remainingChange >= AdaptiveSnapshotPolicy.resetJumpChange
    )
  }
}

enum CodexResetKindClassifier {
  static let scheduledWindowTolerance: TimeInterval = 15 * 60

  static func classify(
    previous: LimitValue?,
    current: LimitValue
  ) -> CodexResetKind? {
    guard
      let previous,
      current.remainingPercent - previous.remainingPercent
        >= AdaptiveSnapshotPolicy.resetJumpChange
    else {
      return nil
    }

    if let previousResetAt = previous.resetsAt,
      let currentResetAt = current.resetsAt
    {
      let currentWindowStartedAt = currentResetAt.addingTimeInterval(
        -WeeklyPacing.duration
      )
      if abs(currentWindowStartedAt.timeIntervalSince(previousResetAt))
        <= scheduledWindowTolerance
      {
        return .automatic
      }
    }

    return .manual
  }
}

enum SnapshotInterval: Int, CaseIterable, Codable, Identifiable, Sendable {
  case automatic = 0
  case fifteenMinutes = 15
  case thirtyMinutes = 30
  case oneHour = 60
  case twoHours = 120
  case fourHours = 240

  var id: Int { rawValue }
  var seconds: TimeInterval { TimeInterval(rawValue * 60) }

  func title(language: AppLanguage) -> String {
    switch self {
    case .automatic:
      language.text("Automatic", "Автоматически")
    case .fifteenMinutes:
      language.text("15 minutes", "15 минут")
    case .thirtyMinutes:
      language.text("30 minutes", "30 минут")
    case .oneHour:
      language.text("1 hour", "1 час")
    case .twoHours:
      language.text("2 hours", "2 часа")
    case .fourHours:
      language.text("4 hours", "4 часа")
    }
  }
}

enum SnapshotSessionGap: Int, CaseIterable, Identifiable, Sendable {
  case oneHour = 60
  case twoHours = 120
  case threeHours = 180
  case fourHours = 240
  case sixHours = 360

  var id: Int { rawValue }
  var seconds: TimeInterval { TimeInterval(rawValue * 60) }

  func title(language: AppLanguage) -> String {
    let hours = rawValue / 60
    return language.text(
      "\(hours)h",
      "\(hours) ч"
    )
  }
}

enum SnapshotRetention: String, CaseIterable, Codable, Identifiable, Sendable {
  case oneWeek
  case oneMonth
  case sixMonths
  case oneYear
  case forever

  var id: String { rawValue }

  var days: Int? {
    switch self {
    case .oneWeek: 7
    case .oneMonth: 30
    case .sixMonths: 183
    case .oneYear: 365
    case .forever: nil
    }
  }

  func title(language: AppLanguage) -> String {
    switch self {
    case .oneWeek:
      language.text("1 week", "1 неделя")
    case .oneMonth:
      language.text("1 month", "1 месяц")
    case .sixMonths:
      language.text("6 months", "6 месяцев")
    case .oneYear:
      language.text("1 year", "1 год")
    case .forever:
      language.text("Never delete", "Не удалять")
    }
  }
}

enum AdaptiveSnapshotPolicy {
  static let minimumChangeInterval: TimeInterval = 15 * 60
  static let heartbeatInterval: TimeInterval = 60 * 60
  static let rapidResetInterval: TimeInterval = 60
  static let meaningfulChange = 0.5
  static let resetJumpChange = 5.0

  static func shouldCapture(
    previous: UsageSnapshot?,
    current: UsageSnapshot
  ) -> Bool {
    guard current.hasValues else { return false }
    guard let previous else { return true }

    let elapsed = current.capturedAt.timeIntervalSince(previous.capturedAt)
    guard elapsed >= rapidResetInterval else { return false }
    if elapsed >= heartbeatInterval {
      return true
    }

    var deltas = [
      delta(previous.codexWeeklyRemaining, current.codexWeeklyRemaining)
    ]
    if previous.effectiveClaudeAccount == current.effectiveClaudeAccount {
      deltas.append(contentsOf: [
        delta(previous.claudeSessionRemaining, current.claudeSessionRemaining),
        delta(previous.claudeWeeklyRemaining, current.claudeWeeklyRemaining),
        delta(previous.claudeFableRemaining, current.claudeFableRemaining),
      ])
    }
    let resolvedDeltas = deltas
    .compactMap { $0 }

    if resolvedDeltas.contains(where: { $0 >= resetJumpChange }) {
      return true
    }
    return elapsed >= minimumChangeInterval
      && resolvedDeltas.contains(where: { $0 >= meaningfulChange })
  }

  static func resetBuckets(
    previous: UsageSnapshot?,
    current: UsageSnapshot
  ) -> Set<ForecastBucket> {
    guard let previous else { return [] }
    var result: Set<ForecastBucket> = []
    if isReset(
      previous.codexWeeklyRemaining,
      current.codexWeeklyRemaining
    ) {
      result.insert(.codex)
    }
    if previous.effectiveClaudeAccount == current.effectiveClaudeAccount {
      if isReset(
        previous.claudeWeeklyRemaining,
        current.claudeWeeklyRemaining
      ) {
        result.insert(.claude)
      }
      if isReset(
        previous.claudeFableRemaining,
        current.claudeFableRemaining
      ) {
        result.insert(.fable)
      }
    }
    return result
  }

  private static func delta(_ previous: Double?, _ current: Double?) -> Double? {
    switch (previous, current) {
    case (.some(let previous), .some(let current)):
      abs(current - previous)
    case (.none, .some):
      100
    case (.some, .none):
      nil
    case (.none, .none):
      nil
    }
  }

  private static func isReset(_ previous: Double?, _ current: Double?) -> Bool {
    guard let previous, let current else { return false }
    return current - previous >= resetJumpChange
  }
}

enum LimitBarError: LocalizedError {
  case executableNotFound(String)
  case localClientFailure(String)
  case rpcTimeout(String)
  case rpcClosed
  case malformedResponse(String)
  case credentialsLocked(String)
  case credentialTimeout(String)
  case notAuthenticated(String)
  case http(Int, retryAfter: TimeInterval?)

  var errorDescription: String? {
    message(language: .english)
  }

  func message(language: AppLanguage) -> String {
    switch self {
    case .executableNotFound(let name):
      language.text("\(name) CLI not found", "\(name) CLI не найден")
    case .localClientFailure(let name):
      language.text(
        "\(name) is unavailable",
        "\(name) недоступен"
      )
    case .rpcTimeout(let method):
      language.text(
        "Codex did not respond to \(method)",
        "Codex не ответил на \(method)"
      )
    case .rpcClosed:
      language.text("Codex app-server exited", "Codex app-server завершился")
    case .malformedResponse(let message):
      language.text("Invalid response: \(message)", "Некорректный ответ: \(message)")
    case .credentialsLocked(let provider):
      language.text(
        "\(provider) credentials require unlocking",
        "Нужно разблокировать учётные данные \(provider)"
      )
    case .credentialTimeout(let provider):
      language.text(
        "\(provider) credential lookup timed out",
        "Истекло время чтения учётных данных \(provider)"
      )
    case .notAuthenticated(let provider):
      if provider == "Codex" {
        language.text(
          "Codex CLI is not authenticated. Run `codex login`",
          "Codex CLI не авторизован. Выполните `codex login`"
        )
      } else if provider == "Cursor" {
        language.text(
          "Cursor CLI is not authenticated. Run `cursor-agent login`",
          "Cursor CLI не авторизован. Выполните `cursor-agent login`"
        )
      } else {
        language.text(
          "\(provider) usage credentials are missing, invalid, or expired",
          "Usage credentials \(provider) отсутствуют, некорректны или истекли"
        )
      }
    case .http(let code, _):
      "HTTP \(code)"
    }
  }

  var isRetryable: Bool {
    switch self {
    case .rpcTimeout, .rpcClosed, .malformedResponse, .credentialTimeout:
      true
    case .http(let code, _):
      code == 408 || code == 429 || code >= 500
    case .executableNotFound, .localClientFailure,
      .credentialsLocked, .notAuthenticated:
      false
    }
  }
}

enum RetryAfterParser {
  static func delay(
    from value: String?,
    now: Date = Date()
  ) -> TimeInterval? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if let seconds = TimeInterval(trimmed), seconds >= 0 {
      return seconds
    }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
    guard let retryAt = formatter.date(from: trimmed) else { return nil }
    return max(0, retryAt.timeIntervalSince(now))
  }
}

enum RateLimitRetryPolicy {
  static let fallbackDelay: TimeInterval = 5 * 60

  static func delay(for error: Error) -> TimeInterval? {
    guard
      let error = error as? LimitBarError,
      case .http(let code, let retryAfter) = error,
      code == 429
    else {
      return nil
    }
    return max(1, retryAfter ?? fallbackDelay)
  }
}
