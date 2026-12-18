import Foundation
import UserNotifications

struct CodexResetCreditObservation: Equatable {
  let newIDs: Set<String>
  let rememberedIDs: Set<String>
}

enum CodexResetCreditNotificationPolicy {
  static func observe(
    currentIDs: Set<String>,
    rememberedIDs: Set<String>?
  ) -> CodexResetCreditObservation {
    guard let rememberedIDs else {
      return CodexResetCreditObservation(
        newIDs: [],
        rememberedIDs: currentIDs
      )
    }
    return CodexResetCreditObservation(
      newIDs: currentIDs.subtracting(rememberedIDs),
      rememberedIDs: rememberedIDs.union(currentIDs)
    )
  }
}

enum WeeklyLimitThresholds {
  struct Boundary: Equatable, Sendable {
    let consumedParts: Int
    let totalParts: Int
    let remainingPercent: Double
  }

  static let boundaries = boundaries(count: 6)

  static func boundaries(count: Int) -> [Boundary] {
    let count = max(0, min(6, count))
    guard count > 0 else { return [] }
    let totalParts = count + 1
    return (1...count).map { consumedParts in
      Boundary(
        consumedParts: consumedParts,
        totalParts: totalParts,
        remainingPercent: 100 - (100 / Double(totalParts) * Double(consumedParts))
      )
    }
  }

  static func crossed(
    from previous: Double,
    to current: Double,
    boundaryCount: Int = 6
  ) -> [Boundary] {
    boundaries(count: boundaryCount).filter { boundary in
      previous > boundary.remainingPercent && current <= boundary.remainingPercent
    }
  }

  static func distanceToNextBoundary(
    from remainingPercent: Double,
    boundaryCount: Int = 6
  ) -> Double? {
    let remainingPercent = max(0, min(100, remainingPercent))
    guard
      let nextBoundary = boundaries(count: boundaryCount).first(where: {
        $0.remainingPercent < remainingPercent
      })
    else {
      return nil
    }
    return remainingPercent - nextBoundary.remainingPercent
  }
}

enum WeeklyWorkSchedule {
  static let defaultWorkdayCount = 7

  static func boundaryCount(forWorkdayCount workdayCount: Int) -> Int {
    max(1, min(7, workdayCount)) - 1
  }

  static func workdayCount(forBoundaryCount boundaryCount: Int) -> Int {
    max(0, min(6, boundaryCount)) + 1
  }
}

enum WeeklyBarTicks {
  static func remainingPercents(count: Int) -> [Double] {
    WeeklyLimitThresholds.boundaries(count: count).map(\.remainingPercent)
  }
}

enum WeeklyPacing {
  static let displayTolerancePercentagePoints = 0.5

  enum CorridorPosition: Equatable, Sendable {
    case below(deltaPercentagePoints: Double)
    case within
    case ahead(deltaPercentagePoints: Double)
  }

  struct Corridor: Equatable, Sendable {
    let allowanceFloorRemainingPercent: Double
    let realTimeIdealRemainingPercent: Double
    let position: CorridorPosition
  }

  struct Comparison: Equatable, Sendable {
    let allowanceFloorRemainingPercent: Double
    let deltaPercentagePoints: Double
    let isOverspent: Bool
  }

  static let duration: TimeInterval = 7 * 24 * 60 * 60

  static func idealRemainingPercent(resetAt: Date?, now: Date = Date()) -> Double? {
    guard let resetAt else { return nil }
    let remainingTime = resetAt.timeIntervalSince(now)
    guard remainingTime > 0 else { return 0 }
    return max(0, min(100, remainingTime / duration * 100))
  }

  static func allowanceFloorRemainingPercent(
    resetAt: Date?,
    boundaryCount: Int = 6,
    now: Date = Date()
  ) -> Double? {
    guard let resetAt else { return nil }
    let remainingTime = resetAt.timeIntervalSince(now)
    guard remainingTime > 0 else { return 0 }

    let totalParts = max(1, boundaryCount + 1)
    let allowanceDuration = duration / Double(totalParts)
    let elapsed = max(0, duration - min(duration, remainingTime))
    let elapsedParts = Int(floor(elapsed / allowanceDuration))
    let availableParts = min(totalParts, elapsedParts + 1)
    return max(0, 100 - Double(availableParts) * (100 / Double(totalParts)))
  }

  static func comparison(
    actualRemainingPercent: Double,
    resetAt: Date?,
    boundaryCount: Int = 6,
    now: Date = Date()
  ) -> Comparison? {
    guard
      let allowanceFloor = allowanceFloorRemainingPercent(
        resetAt: resetAt,
        boundaryCount: boundaryCount,
        now: now
      )
    else {
      return nil
    }
    let isOverspent = actualRemainingPercent < allowanceFloor
    return Comparison(
      allowanceFloorRemainingPercent: allowanceFloor,
      deltaPercentagePoints: abs(actualRemainingPercent - allowanceFloor),
      isOverspent: isOverspent
    )
  }

  static func hasMissedTarget(
    actualRemainingPercent: Double?,
    targetRemainingPercent: Double?
  ) -> Bool {
    guard
      let actualRemainingPercent,
      let targetRemainingPercent
    else {
      return false
    }
    return actualRemainingPercent < targetRemainingPercent
  }

  static func corridor(
    actualRemainingPercent: Double,
    resetAt: Date?,
    boundaryCount: Int = 6,
    now: Date = Date()
  ) -> Corridor? {
    guard
      let allowanceFloor = allowanceFloorRemainingPercent(
        resetAt: resetAt,
        boundaryCount: boundaryCount,
        now: now
      ),
      let realTimeIdeal = idealRemainingPercent(resetAt: resetAt, now: now)
    else {
      return nil
    }

    let position: CorridorPosition
    if actualRemainingPercent
      < allowanceFloor - displayTolerancePercentagePoints
    {
      position = .below(
        deltaPercentagePoints: allowanceFloor - actualRemainingPercent
      )
    } else if actualRemainingPercent
      <= realTimeIdeal + displayTolerancePercentagePoints
    {
      position = .within
    } else {
      position = .ahead(
        deltaPercentagePoints: actualRemainingPercent - realTimeIdeal
      )
    }

    return Corridor(
      allowanceFloorRemainingPercent: allowanceFloor,
      realTimeIdealRemainingPercent: realTimeIdeal,
      position: position
    )
  }
}

enum ForecastWarningRules {
  static func leadTime(
    forecast: UsageForecast?,
    resetAt: Date?
  ) -> TimeInterval? {
    guard
      case .depletes(let depletionAt)? = forecast?.outcome,
      let resetAt,
      depletionAt < resetAt
    else {
      return nil
    }
    return resetAt.timeIntervalSince(depletionAt)
  }

  static func shouldNotify(previouslyAtRisk: Bool, leadTime: TimeInterval?) -> Bool {
    leadTime != nil && !previouslyAtRisk
  }
}

final class WeeklyThresholdNotifier: NSObject, UNUserNotificationCenterDelegate {
  private static let notificationSound = UNNotificationSound(
    named: UNNotificationSoundName("LimitBarChime.wav")
  )
  private static let codexResetCreditIDsKey = "codexResetCreditIDs.v1"

  private enum Vendor: String {
    case codex
    case claude
    case fable

    var title: String {
      switch self {
      case .codex: "Codex"
      case .claude: "Claude"
      case .fable: "Fable"
      }
    }

    var defaultsKey: String {
      "weeklyRemaining.\(rawValue)"
    }

    var forecastRiskKey: String {
      "forecastRisk.\(rawValue)"
    }

    var forecastResetKey: String {
      "forecastReset.\(rawValue)"
    }
  }

  private let center = UNUserNotificationCenter.current()
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    super.init()
    center.delegate = self
    Task {
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }
  }

  func accessState() async -> NotificationAccessState {
    let settings = await center.notificationSettings()
    switch settings.authorizationStatus {
    case .authorized, .provisional, .ephemeral:
      return .enabled
    case .denied:
      return .denied
    case .notDetermined:
      return .unknown
    @unknown default:
      return .unknown
    }
  }

  func requestAccessAndSendTest(language: AppLanguage) async -> NotificationAccessState {
    var state = await accessState()
    if state == .unknown {
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
      state = await accessState()
    }
    guard state == .enabled else {
      return state
    }

    let content = UNMutableNotificationContent()
    content.title = language.text("LimitBar is working", "LimitBar работает")
    content.body = language.text(
      "Weekly limit boundary notifications are enabled.",
      "Уведомления о границах недельных лимитов включены."
    )
    content.sound = Self.notificationSound
    try? await center.add(
      UNNotificationRequest(
        identifier: "limitbar.test.\(UUID().uuidString)",
        content: content,
        trigger: nil
      )
    )
    return state
  }

  func observe(
    codexRemaining: Double?,
    claudeRemaining: Double?,
    fableRemaining: Double?,
    boundaryCount: Int,
    language: AppLanguage
  ) {
    if let codexRemaining {
      observe(
        codexRemaining,
        vendor: .codex,
        boundaryCount: boundaryCount,
        language: language
      )
    }
    if let claudeRemaining {
      observe(
        claudeRemaining,
        vendor: .claude,
        boundaryCount: boundaryCount,
        language: language
      )
    }
    if let fableRemaining {
      observe(
        fableRemaining,
        vendor: .fable,
        boundaryCount: boundaryCount,
        language: language
      )
    }
  }

  func observeProviderStatus(
    _ current: OfficialServiceState?,
    provider: Provider,
    language: AppLanguage
  ) {
    guard let current else { return }
    let defaultsKey = "officialServiceState.\(provider.rawValue)"
    defer {
      defaults.set(current.rawValue, forKey: defaultsKey)
    }
    guard
      let previousRawValue = defaults.string(forKey: defaultsKey),
      let previous = OfficialServiceState(rawValue: previousRawValue),
      let direction = ProviderStatusTransition.direction(
        from: previous,
        to: current
      )
    else {
      return
    }

    let providerTitle =
      switch provider {
      case .codex: "Codex"
      case .claude: "Claude"
      }
    let content = UNMutableNotificationContent()
    switch direction {
    case .worsened:
      content.title = language.text(
        "\(providerTitle) service status worsened",
        "Статус \(providerTitle) ухудшился"
      )
      content.body = current.title(language: language)
    case .improved:
      content.title =
        current == .operational
        ? language.text(
          "\(providerTitle) service recovered",
          "\(providerTitle) восстановлен"
        )
        : language.text(
          "\(providerTitle) service status improved",
          "Статус \(providerTitle) улучшился"
        )
      content.body =
        current == .operational
        ? language.text(
          "No active incident is reported.",
          "Активных инцидентов не объявлено."
        )
        : current.title(language: language)
    }
    content.sound = Self.notificationSound
    center.add(
      UNNotificationRequest(
        identifier:
          "limitbar.\(provider.rawValue).status.\(current.rawValue).\(UUID().uuidString)",
        content: content,
        trigger: nil
      )
    )
  }

  func observeCodexResetCredits(
    _ credits: [CodexResetCredit],
    language: AppLanguage
  ) {
    let currentIDs = Set(credits.map(\.id))
    let rememberedIDs = defaults.array(
      forKey: Self.codexResetCreditIDsKey
    ) as? [String]
    let observation = CodexResetCreditNotificationPolicy.observe(
      currentIDs: currentIDs,
      rememberedIDs: rememberedIDs.map(Set.init)
    )
    defaults.set(
      observation.rememberedIDs.sorted(),
      forKey: Self.codexResetCreditIDsKey
    )

    let newCredits = credits
      .filter { observation.newIDs.contains($0.id) }
      .sorted { $0.expiresAt < $1.expiresAt }
    guard let first = newCredits.first else { return }

    let content = UNMutableNotificationContent()
    if newCredits.count == 1 {
      content.title = language.text(
        "Codex: new full reset banked",
        "Codex: сохранён новый полный сброс"
      )
    } else {
      content.title = language.text(
        "Codex: \(newCredits.count) new full resets banked",
        "Codex: сохранено новых полных сбросов — \(newCredits.count)"
      )
    }
    let expiry = first.expiresAt.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(language == .english
          ? Locale(identifier: "en_US")
          : Locale(identifier: "ru_RU"))
    )
    content.body = language.text(
      "Available: \(credits.count) · nearest expiry \(expiry)",
      "Доступно: \(credits.count) · ближайший сгорит \(expiry)"
    )
    content.sound = Self.notificationSound
    center.add(
      UNNotificationRequest(
        identifier: "limitbar.codex.reset-credit.\(first.id)",
        content: content,
        trigger: nil
      )
    )
  }

  func observeForecasts(
    codex: UsageForecast?,
    codexResetAt: Date?,
    claude: UsageForecast?,
    claudeResetAt: Date?,
    fable: UsageForecast?,
    fableResetAt: Date?,
    language: AppLanguage
  ) {
    observeForecast(
      codex,
      resetAt: codexResetAt,
      vendor: .codex,
      language: language
    )
    observeForecast(
      claude,
      resetAt: claudeResetAt,
      vendor: .claude,
      language: language
    )
    observeForecast(
      fable,
      resetAt: fableResetAt,
      vendor: .fable,
      language: language
    )
  }

  func resetForecastWarnings() {
    for vendor in [Vendor.codex, .claude, .fable] {
      defaults.removeObject(forKey: vendor.forecastRiskKey)
      defaults.removeObject(forKey: vendor.forecastResetKey)
    }
  }

  func resetClaudeAccountTracking() {
    for vendor in [Vendor.claude, .fable] {
      defaults.removeObject(forKey: vendor.defaultsKey)
      defaults.removeObject(forKey: vendor.forecastRiskKey)
      defaults.removeObject(forKey: vendor.forecastResetKey)
    }
  }

  func resetForecastWarnings(for buckets: Set<ForecastBucket>) {
    for bucket in buckets {
      let vendor: Vendor =
        switch bucket {
        case .codex: .codex
        case .claude: .claude
        case .fable: .fable
        }
      defaults.removeObject(forKey: vendor.forecastRiskKey)
      defaults.removeObject(forKey: vendor.forecastResetKey)
    }
  }

  private func observe(
    _ current: Double,
    vendor: Vendor,
    boundaryCount: Int,
    language: AppLanguage
  ) {
    defer {
      defaults.set(current, forKey: vendor.defaultsKey)
    }

    guard defaults.object(forKey: vendor.defaultsKey) != nil else {
      return
    }

    let previous = defaults.double(forKey: vendor.defaultsKey)
    let crossed = WeeklyLimitThresholds.crossed(
      from: previous,
      to: current,
      boundaryCount: boundaryCount
    )
    guard let latest = crossed.last else {
      return
    }

    let content = UNMutableNotificationContent()
    if crossed.count == 1 {
      content.title = language.text(
        "\(vendor.title): \(latest.consumedParts)/\(latest.totalParts) of weekly limit used",
        "\(vendor.title): использовано \(latest.consumedParts)/\(latest.totalParts) недельного лимита"
      )
    } else {
      content.title = language.text(
        "\(vendor.title): crossed \(crossed.count) limit boundaries",
        "\(vendor.title): пересечено границ лимита: \(crossed.count)"
      )
    }
    let threshold = latest.remainingPercent.formatted(
      .number
        .locale(language == .english ? Locale(identifier: "en_US") : Locale(identifier: "ru_RU"))
        .precision(.fractionLength(1))
    )
    let remaining = current.formatted(
      .number
        .locale(language == .english ? Locale(identifier: "en_US") : Locale(identifier: "ru_RU"))
        .precision(.fractionLength(0))
    )
    content.body = language.text(
      "\(remaining)% remaining · latest boundary \(threshold)%",
      "Осталось \(remaining)% · последняя граница \(threshold)%"
    )
    content.sound = Self.notificationSound

    let identifier =
      "limitbar.\(vendor.rawValue).weekly.\(latest.consumedParts).\(UUID().uuidString)"
    center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
  }

  private func observeForecast(
    _ forecast: UsageForecast?,
    resetAt: Date?,
    vendor: Vendor,
    language: AppLanguage
  ) {
    guard let forecast, let resetAt else { return }
    let leadTime = ForecastWarningRules.leadTime(
      forecast: forecast,
      resetAt: resetAt
    )
    let currentReset = resetAt.timeIntervalSince1970
    let previousReset =
      defaults.object(forKey: vendor.forecastResetKey) == nil
      ? nil
      : defaults.double(forKey: vendor.forecastResetKey)
    let sameWindow = previousReset.map { abs($0 - currentReset) < 60 } == true
    let previouslyAtRisk =
      sameWindow
      && defaults.bool(forKey: vendor.forecastRiskKey)

    defaults.set(leadTime != nil, forKey: vendor.forecastRiskKey)
    defaults.set(currentReset, forKey: vendor.forecastResetKey)

    guard
      ForecastWarningRules.shouldNotify(
        previouslyAtRisk: previouslyAtRisk,
        leadTime: leadTime
      ),
      let leadTime
    else {
      return
    }

    let content = UNMutableNotificationContent()
    content.title = language.text(
      "\(vendor.title) may run out before reset",
      "\(vendor.title) может закончиться до сброса"
    )
    let lead = forecastLeadText(leadTime, language: language)
    content.body = language.text(
      "At the current pace, the weekly limit may run out \(lead) before reset.",
      "При текущем темпе недельный лимит может закончиться за \(lead) до сброса."
    )
    content.sound = Self.notificationSound
    center.add(
      UNNotificationRequest(
        identifier: "limitbar.\(vendor.rawValue).forecast.\(Int(currentReset))",
        content: content,
        trigger: nil
      )
    )
  }

  private func forecastLeadText(
    _ interval: TimeInterval,
    language: AppLanguage
  ) -> String {
    let minutes = max(1, Int(interval / 60))
    let days = minutes / (24 * 60)
    let hours = (minutes % (24 * 60)) / 60
    let remainingMinutes = minutes % 60
    if days > 0 {
      return language.text(
        "\(days)d \(hours)h",
        "\(days)д \(hours)ч"
      )
    }
    if hours > 0 {
      return language.text(
        "\(hours)h \(remainingMinutes)m",
        "\(hours)ч \(remainingMinutes)м"
      )
    }
    return language.text(
      "\(remainingMinutes)m",
      "\(remainingMinutes)м"
    )
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }
}
