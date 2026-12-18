import AppKit
import Foundation
import SwiftUI

@MainActor
final class UsageViewModel: ObservableObject {
  @Published private(set) var usage = CurrentUsage.empty
  @Published private(set) var snapshots: [UsageSnapshot] = []
  @Published private(set) var isRefreshing = false
  @Published private(set) var isCodexLoginRunning = false
  @Published private(set) var isCursorLoginRunning = false
  @Published private(set) var isCursorRefreshing = false
  @Published private(set) var isTakingManualSnapshot = false
  @Published private(set) var nextRefreshAt: Date?
  @Published private(set) var manualSnapshotAvailableAt: Date?
  @Published private(set) var snapshotNotice: String?
  @Published private(set) var codexLastSuccessAt: Date?
  @Published private(set) var claudeLastSuccessAt: Date?
  @Published private(set) var cursorLastSuccessAt: Date?
  @Published private(set) var codexOfficialServiceState: OfficialServiceState?
  @Published private(set) var claudeOfficialServiceState: OfficialServiceState?
  @Published private(set) var rateLimitBlockedUntil: Date?
  @Published private(set) var notificationAccess = NotificationAccessState.unknown
  @AppStorage("snapshotIntervalMinutes") private var storedInterval =
    SnapshotInterval.automatic.rawValue
  @AppStorage("weeklyTickCount") private var storedWeeklyTickCount = 6
  @AppStorage("weeklyGhostEnabled") private var storedWeeklyGhostEnabled = true
  @AppStorage("bankedResetsVisible") private var storedBankedResetsVisible = true
  @AppStorage("appLanguage") private var storedLanguage = AppLanguage.english.rawValue
  @AppStorage("codexDisplayMode") private var storedCodexDisplayMode =
    LimitDisplayMode.remaining.rawValue
  @AppStorage("claudeDisplayMode") private var storedClaudeDisplayMode =
    LimitDisplayMode.used.rawValue
  @AppStorage("claudeAccountProfile") private var storedClaudeAccountProfile =
    ClaudeAccountProfile.main.rawValue
  @AppStorage("cursorDisplayMode") private var storedCursorDisplayMode =
    LimitDisplayMode.remaining.rawValue
  @AppStorage("snapshotsEnabled") private var storedSnapshotsEnabled = true
  @AppStorage("automaticPollingEnabled") private var storedAutomaticPollingEnabled = true
  @AppStorage("snapshotRetention") private var storedSnapshotRetention =
    SnapshotRetention.sixMonths.rawValue
  @AppStorage("snapshotSessionGapMinutes") private var storedSnapshotSessionGap =
    SnapshotSessionGap.twoHours.rawValue

  private static let refreshInterval: TimeInterval = 5 * 60
  private static let interactiveRefreshCooldown: TimeInterval = 30
  private static let manualSnapshotCooldown: TimeInterval = 60
  private static let retryDelays: [TimeInterval] = [30, 120, 300]
  private let codexClient = CodexUsageClient()
  private let cursorClient = CursorUsageClient()
  private let snapshotStore = SnapshotStore()
  private let usageCacheStore = UsageCacheStore()
  private let weeklyThresholdNotifier = WeeklyThresholdNotifier()
  private let providerStatusClient = ProviderStatusClient()
  private var refreshTimer: Timer?
  private var snapshotTimer: Timer?
  private var retryTimer: Timer?
  private var consecutiveTransientFailures = 0
  private var wakeObserver: NSObjectProtocol?
  private var sleepObserver: NSObjectProtocol?
  private var isSystemSleeping = false
  private var shouldRecordNextSuccessfulRefresh = false
  private var lastRefreshAttemptAt: Date?
  private var codexLoginProcess: Process?
  private var cursorLoginProcess: Process?
  private var pendingCodexResetKind: CodexResetKind?

  var snapshotInterval: SnapshotInterval {
    get { SnapshotInterval(rawValue: storedInterval) ?? .automatic }
    set {
      objectWillChange.send()
      storedInterval = newValue.rawValue
      scheduleSnapshotTimer()
    }
  }

  var snapshotSessionGap: SnapshotSessionGap {
    get {
      SnapshotSessionGap(rawValue: storedSnapshotSessionGap) ?? .twoHours
    }
    set {
      objectWillChange.send()
      storedSnapshotSessionGap = newValue.rawValue
    }
  }

  var weeklyTickCount: Int {
    get { (0...6).contains(storedWeeklyTickCount) ? storedWeeklyTickCount : 6 }
    set {
      objectWillChange.send()
      storedWeeklyTickCount = max(0, min(6, newValue))
    }
  }

  var weeklyWorkdayCount: Int {
    get {
      WeeklyWorkSchedule.workdayCount(forBoundaryCount: weeklyTickCount)
    }
    set {
      weeklyTickCount = WeeklyWorkSchedule.boundaryCount(
        forWorkdayCount: newValue
      )
    }
  }

  var weeklyGhostEnabled: Bool {
    get { storedWeeklyGhostEnabled }
    set {
      objectWillChange.send()
      storedWeeklyGhostEnabled = newValue
    }
  }

  var bankedResetsVisible: Bool {
    get { storedBankedResetsVisible }
    set {
      objectWillChange.send()
      storedBankedResetsVisible = newValue
    }
  }

  var language: AppLanguage {
    get { AppLanguage(rawValue: storedLanguage) ?? .english }
    set {
      objectWillChange.send()
      storedLanguage = newValue.rawValue
    }
  }

  var claudeDisplayMode: LimitDisplayMode {
    get { LimitDisplayMode(rawValue: storedClaudeDisplayMode) ?? .used }
    set {
      objectWillChange.send()
      storedClaudeDisplayMode = newValue.rawValue
    }
  }

  var availableClaudeAccounts: [ClaudeAccountProfile] {
    ClaudeAccountProfile.available
  }

  var selectedClaudeAccount: ClaudeAccountProfile {
    let available = availableClaudeAccounts
    guard
      let stored = ClaudeAccountProfile(rawValue: storedClaudeAccountProfile),
      available.contains(stored)
    else {
      return available.first ?? .main
    }
    return stored
  }

  func selectClaudeAccount(_ profile: ClaudeAccountProfile) {
    guard
      availableClaudeAccounts.contains(profile),
      profile != selectedClaudeAccount,
      !isRefreshing
    else {
      return
    }
    objectWillChange.send()
    storedClaudeAccountProfile = profile.rawValue
    applyClaudeCache(usageCacheStore.load(), profile: profile)
    weeklyThresholdNotifier.resetClaudeAccountTracking()
    if automaticPollingEnabled {
      Task { await refreshClaudeOnly() }
    }
  }

  var codexDisplayMode: LimitDisplayMode {
    get { LimitDisplayMode(rawValue: storedCodexDisplayMode) ?? .remaining }
    set {
      objectWillChange.send()
      storedCodexDisplayMode = newValue.rawValue
    }
  }

  var cursorDisplayMode: LimitDisplayMode {
    get { LimitDisplayMode(rawValue: storedCursorDisplayMode) ?? .remaining }
    set {
      objectWillChange.send()
      storedCursorDisplayMode = newValue.rawValue
    }
  }

  var snapshotsEnabled: Bool {
    get { storedSnapshotsEnabled }
    set {
      let wasEnabled = storedSnapshotsEnabled
      objectWillChange.send()
      storedSnapshotsEnabled = newValue
      snapshotNotice = nil
      scheduleSnapshotTimer()
      if !newValue {
        shouldRecordNextSuccessfulRefresh = false
      }
      guard newValue, !wasEnabled else { return }
      shouldRecordNextSuccessfulRefresh = true
      if automaticPollingEnabled {
        Task { await refresh() }
      }
    }
  }

  var snapshotRetention: SnapshotRetention {
    get {
      SnapshotRetention(rawValue: storedSnapshotRetention) ?? .sixMonths
    }
    set {
      objectWillChange.send()
      storedSnapshotRetention = newValue.rawValue
      do {
        snapshots = try snapshotStore.prune(retention: newValue)
        snapshotNotice = language.text(
          "Snapshot retention updated",
          "Срок хранения снимков обновлён"
        )
      } catch {
        snapshotNotice = language.text(
          "Could not prune snapshots: \(error.localizedDescription)",
          "Не удалось очистить старые снимки: \(error.localizedDescription)"
        )
      }
    }
  }

  var automaticPollingEnabled: Bool {
    get { storedAutomaticPollingEnabled }
    set {
      objectWillChange.send()
      storedAutomaticPollingEnabled = newValue
      if newValue {
        scheduleSnapshotTimer()
        if canStartRefresh(at: Date()) {
          Task { await refresh() }
        } else {
          scheduleRefreshTimer()
        }
      } else {
        stopAutomaticTimers()
      }
    }
  }

  init() {
    if !UserDefaults.standard.bool(forKey: "adaptiveSnapshotsIntroduced") {
      storedInterval = SnapshotInterval.automatic.rawValue
      UserDefaults.standard.set(true, forKey: "adaptiveSnapshotsIntroduced")
    }
    snapshots = snapshotStore.load(retention: snapshotRetention)
    let cache = usageCacheStore.load() ?? snapshots.first.map(UsageCache.init(snapshot:))
    if let cache {
      usage.codexWeekly = cache.codexWeekly
      usage.codexResetCredits = cache.codexResetCredits ?? []
      codexLastSuccessAt = cache.codexUpdatedAt
      applyClaudeCache(cache, profile: selectedClaudeAccount)
      if ProviderConfiguration.cursorEnabled {
        usage.cursorModels = cache.cursorModels
        usage.cursorOtherModels = cache.cursorOtherModels
        cursorLastSuccessAt = cache.cursorUpdatedAt
      }
      usage.refreshedAt = [
        cache.codexUpdatedAt,
        claudeLastSuccessAt,
        ProviderConfiguration.cursorEnabled ? cache.cursorUpdatedAt : nil,
      ]
        .compactMap { $0 }
        .max()
    }
    scheduleRefreshTimer()
    scheduleSnapshotTimer()
    sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.isSystemSleeping = true
        self?.stopAutomaticTimers()
      }
    }
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.isSystemSleeping = false
        guard self.automaticPollingEnabled else { return }
        await self.refresh()
      }
    }
    Task {
      notificationAccess = await weeklyThresholdNotifier.accessState()
      if automaticPollingEnabled {
        await refresh(recordSnapshot: snapshotsEnabled && snapshots.isEmpty)
      }
    }
  }

  func refresh(
    recordSnapshot: Bool = false,
    snapshotOrigin: SnapshotOrigin = .automatic,
    allowCursorAuthentication: Bool = false
  ) async {
    guard !isRefreshing else { return }
    let requestAt = Date()
    if let rateLimitBlockedUntil, requestAt < rateLimitBlockedUntil {
      if AutomaticPollingPolicy.shouldRun(
        isEnabled: automaticPollingEnabled,
        isSystemSleeping: isSystemSleeping
      ) {
        scheduleRetry(
          after: rateLimitBlockedUntil.timeIntervalSince(requestAt)
        )
      }
      return
    }
    lastRefreshAttemptAt = requestAt
    isRefreshing = true
    defer {
      isRefreshing = false
    }

    if ProviderConfiguration.cursorEnabled {
      startCursorRefreshIfNeeded(
        allowKeychainInteraction: allowCursorAuthentication
      )
    }
    let claudeAccount = selectedClaudeAccount
    let claudeClient = ClaudeUsageClient(profile: claudeAccount)

    async let codexResult: Result<CodexUsageResult, Error> = capture {
      try await self.codexClient.fetch()
    }
    async let claudeResult: Result<ClaudeUsageResult, Error> = capture {
      try await claudeClient.fetch()
    }
    async let codexStatus = providerStatusClient.fetch(for: .codex)
    async let claudeStatus = providerStatusClient.fetch(for: .claude)
    let (codex, claude, resolvedCodexStatus, resolvedClaudeStatus) = await (
      codexResult,
      claudeResult,
      codexStatus,
      claudeStatus
    )
    updateOfficialServiceState(resolvedCodexStatus?.state, for: .codex)
    updateOfficialServiceState(resolvedClaudeStatus?.state, for: .claude)
    let now = Date()
    let resolvedCodexIssue = providerIssue(
      for: codex.failureValue,
      officialState: resolvedCodexStatus?.state
    )
    let resolvedClaudeIssue = providerIssue(
      for: claude.failureValue,
      officialState: resolvedClaudeStatus?.state
    )
    switch codex {
    case .success(let value):
      let previous = usage.codexWeekly
      if let resetKind = CodexResetKindClassifier.classify(
        previous: previous,
        current: value.weekly
      ) {
        pendingCodexResetKind = resetKind
      }
      usage.codexWeekly = value.weekly
      if let resetCredits = value.resetCredits {
        usage.codexResetCredits = resetCredits
      }
      usage.codexIssue = nil
      codexLastSuccessAt = now
    case .failure:
      usage.codexIssue = resolvedCodexIssue
    }

    if claudeAccount == selectedClaudeAccount {
      switch claude {
      case .success(let value):
        usage.claudeSession = value.session
        usage.claudeWeekly = value.weekly
        usage.claudeFable = value.fable
        if let bankedResets = value.bankedResets {
          usage.claudeBankedResets = bankedResets
        }
        usage.claudeIssue = nil
        claudeLastSuccessAt = now
      case .failure:
        usage.claudeIssue = resolvedClaudeIssue
      }
    }

    usage.refreshedAt = now
    weeklyThresholdNotifier.observe(
      codexRemaining: codex.successValue?.weekly.remainingPercent,
      claudeRemaining: claude.successValue?.weekly?.remainingPercent,
      fableRemaining: claude.successValue?.fable?.remainingPercent,
      boundaryCount: weeklyGhostEnabled ? weeklyTickCount : 0,
      language: language
    )
    if let resetCredits = codex.successValue?.resetCredits {
      weeklyThresholdNotifier.observeCodexResetCredits(
        resetCredits,
        language: language
      )
    }

    if recordSnapshot || shouldRecordNextSuccessfulRefresh {
      let origin = recordSnapshot ? snapshotOrigin : .automatic
      let snapshot = makeSnapshot(origin: origin)
      if snapshot.hasValues {
        persistSnapshot(snapshot, showConfirmation: false)
        shouldRecordNextSuccessfulRefresh = false
      }
    } else if snapshotsEnabled, snapshotInterval == .automatic {
      saveAdaptiveSnapshotIfNeeded()
    }
    observeForecastWarnings()
    persistUsageCache()
    scheduleRefreshTimer()
    scheduleRetryIfNeeded(
      errors: [codex.failureValue, claude.failureValue].compactMap { $0 }
    )
  }

  func saveSnapshot(showConfirmation: Bool = false) {
    guard snapshotsEnabled else { return }
    persistSnapshot(
      makeSnapshot(origin: .automatic),
      showConfirmation: showConfirmation
    )
  }

  private func saveAdaptiveSnapshotIfNeeded() {
    let candidate = makeSnapshot(origin: .automatic)
    guard
      AdaptiveSnapshotPolicy.shouldCapture(
        previous: previousSnapshot(for: candidate),
        current: candidate
      )
    else {
      return
    }
    persistSnapshot(candidate, showConfirmation: false)
  }

  private func makeSnapshot(origin: SnapshotOrigin) -> UsageSnapshot {
    var snapshotUsage = usage
    if usage.codexIssue != nil {
      snapshotUsage.codexWeekly = nil
    }
    if usage.claudeIssue != nil {
      snapshotUsage.claudeSession = nil
      snapshotUsage.claudeWeekly = nil
      snapshotUsage.claudeFable = nil
    }
    return UsageSnapshot(
      usage: snapshotUsage,
      origin: origin,
      codexResetKind: pendingCodexResetKind,
      claudeAccount: selectedClaudeAccount
    )
  }

  func snapshots(for account: ClaudeAccountProfile) -> [UsageSnapshot] {
    snapshots.filter { $0.effectiveClaudeAccount == account }
  }

  func canTakeManualSnapshot(at now: Date = Date()) -> Bool {
    guard
      snapshotsEnabled,
      !isRefreshing,
      !isTakingManualSnapshot,
      canStartRefresh(at: now)
    else {
      return false
    }
    return manualSnapshotAvailableAt.map { now >= $0 } ?? true
  }

  func canRefreshManually(at now: Date = Date()) -> Bool {
    !isRefreshing && canStartRefresh(at: now)
  }

  func refreshManually(at now: Date = Date()) async {
    guard canRefreshManually(at: now) else { return }
    await refresh()
  }

  func refreshClaudeOnly() async {
    guard !isRefreshing else { return }
    isRefreshing = true
    defer {
      isRefreshing = false
    }

    let profile = selectedClaudeAccount
    let client = ClaudeUsageClient(profile: profile)
    async let result: Result<ClaudeUsageResult, Error> = capture {
      try await client.fetch()
    }
    async let status = providerStatusClient.fetch(for: .claude)
    let (resolvedResult, resolvedStatus) = await (result, status)
    updateOfficialServiceState(resolvedStatus?.state, for: .claude)
    guard profile == selectedClaudeAccount else { return }
    let now = Date()
    switch resolvedResult {
    case .success(let value):
      usage.claudeSession = value.session
      usage.claudeWeekly = value.weekly
      usage.claudeFable = value.fable
      if let bankedResets = value.bankedResets {
        usage.claudeBankedResets = bankedResets
      }
      usage.claudeIssue = nil
      claudeLastSuccessAt = now
      usage.refreshedAt = now
      persistUsageCache()
    case .failure(let error):
      usage.claudeIssue = providerIssue(
        for: error,
        officialState: resolvedStatus?.state
      )
    }
    scheduleRefreshTimer()
  }

  func refreshCodexOnly() async {
    guard !isRefreshing else { return }
    isRefreshing = true
    defer {
      isRefreshing = false
    }

    async let result: Result<CodexUsageResult, Error> = capture {
      try await self.codexClient.fetch()
    }
    async let status = providerStatusClient.fetch(for: .codex)
    let (resolvedResult, resolvedStatus) = await (result, status)
    updateOfficialServiceState(resolvedStatus?.state, for: .codex)
    let now = Date()
    switch resolvedResult {
    case .success(let value):
      let previous = usage.codexWeekly
      if let resetKind = CodexResetKindClassifier.classify(
        previous: previous,
        current: value.weekly
      ) {
        pendingCodexResetKind = resetKind
      }
      usage.codexWeekly = value.weekly
      if let resetCredits = value.resetCredits {
        usage.codexResetCredits = resetCredits
      }
      usage.codexIssue = nil
      usage.refreshedAt = now
      codexLastSuccessAt = now
      if let resetCredits = value.resetCredits {
        weeklyThresholdNotifier.observeCodexResetCredits(
          resetCredits,
          language: language
        )
      }
      persistUsageCache()
    case .failure(let error):
      usage.codexIssue = providerIssue(
        for: error,
        officialState: resolvedStatus?.state
      )
    }
    scheduleRefreshTimer()
  }

  func signInToCodex() {
    guard !isCodexLoginRunning else { return }
    guard let executableURL = CodexUsageClient.executableURL() else {
      usage.codexIssue = ProviderIssue(
        kind: .localClient,
        detail: LimitBarError.executableNotFound("Codex")
          .message(language: language),
        officialServiceState: nil
      )
      return
    }

    let process = Process()
    process.executableURL = executableURL
    process.arguments = ["login"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { [weak self] process in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.codexLoginProcess = nil
        self.isCodexLoginRunning = false
        if process.terminationStatus == 0 {
          await self.refreshCodexOnly()
        }
      }
    }

    do {
      try process.run()
      codexLoginProcess = process
      isCodexLoginRunning = true
    } catch {
      usage.codexIssue = ProviderIssue(
        kind: .localClient,
        detail: error.localizedDescription,
        officialServiceState: nil
      )
    }
  }

  func signInToCursor() {
    guard !isCursorLoginRunning else { return }
    guard let executableURL = CursorUsageClient.executableURL() else {
      usage.cursorIssue = ProviderIssue(
        kind: .localClient,
        detail: LimitBarError.executableNotFound("Cursor")
          .message(language: language),
        officialServiceState: nil
      )
      return
    }

    let process = Process()
    process.executableURL = executableURL
    process.arguments = ["login"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { [weak self] process in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.cursorLoginProcess = nil
        self.isCursorLoginRunning = false
        if process.terminationStatus == 0 {
          await self.refreshCursorOnly(allowKeychainInteraction: true)
        }
      }
    }

    do {
      try process.run()
      cursorLoginProcess = process
      isCursorLoginRunning = true
    } catch {
      usage.cursorIssue = ProviderIssue(
        kind: .localClient,
        detail: error.localizedDescription,
        officialServiceState: nil
      )
    }
  }

  func refreshCursorOnly(
    allowKeychainInteraction: Bool = false
  ) async {
    guard !isCursorRefreshing else { return }
    isCursorRefreshing = true
    await performCursorRefresh(
      allowKeychainInteraction: allowKeychainInteraction,
      scheduleNextRefresh: true
    )
  }

  private func startCursorRefreshIfNeeded(
    allowKeychainInteraction: Bool
  ) {
    guard !isCursorRefreshing else { return }
    isCursorRefreshing = true
    Task { @MainActor [weak self] in
      await self?.performCursorRefresh(
        allowKeychainInteraction: allowKeychainInteraction,
        scheduleNextRefresh: false
      )
    }
  }

  private func performCursorRefresh(
    allowKeychainInteraction: Bool,
    scheduleNextRefresh: Bool
  ) async {
    defer {
      isCursorRefreshing = false
      if scheduleNextRefresh {
        scheduleRefreshTimer()
      }
    }

    let result: Result<CursorUsageResult, Error> = await capture {
      try await self.cursorClient.fetch(
        allowKeychainInteraction: allowKeychainInteraction
      )
    }
    let now = Date()
    switch result {
    case .success(let value):
      usage.cursorModels = value.cursorModels
      usage.cursorOtherModels = value.otherModels
      usage.cursorIssue = nil
      cursorLastSuccessAt = now
      usage.refreshedAt = now
      persistUsageCache()
    case .failure(let error):
      usage.cursorIssue = providerIssue(for: error, officialState: nil)
    }
  }

  @discardableResult
  func takeManualSnapshotNow(at now: Date = Date()) async -> Bool {
    guard canTakeManualSnapshot(at: now) else { return false }
    isTakingManualSnapshot = true
    manualSnapshotAvailableAt = now.addingTimeInterval(
      Self.manualSnapshotCooldown
    )
    defer {
      isTakingManualSnapshot = false
    }

    let previousSnapshotID = snapshots.first?.id
    await refresh(
      recordSnapshot: true,
      snapshotOrigin: .manual,
      allowCursorAuthentication: true
    )
    return snapshots.first?.id != previousSnapshotID
  }

  private func persistSnapshot(
    _ snapshot: UsageSnapshot,
    showConfirmation: Bool
  ) {
    do {
      let resetBuckets = AdaptiveSnapshotPolicy.resetBuckets(
        previous: previousSnapshot(for: snapshot),
        current: snapshot
      )
      if !resetBuckets.isEmpty {
        weeklyThresholdNotifier.resetForecastWarnings(for: resetBuckets)
      }
      snapshots = try snapshotStore.append(
        snapshot,
        retention: snapshotRetention
      )
      if snapshot.codexResetKind != nil {
        pendingCodexResetKind = nil
      }
      observeForecastWarnings()
      if showConfirmation {
        showSnapshotSavedNotice()
      }
    } catch {
      if showConfirmation {
        snapshotNotice = language.text(
          "Could not save snapshot: \(error.localizedDescription)",
          "Не удалось сохранить снимок: \(error.localizedDescription)"
        )
      }
    }
  }

  private func previousSnapshot(
    for snapshot: UsageSnapshot
  ) -> UsageSnapshot? {
    snapshots.first {
      $0.effectiveClaudeAccount == snapshot.effectiveClaudeAccount
    }
  }

  private func showSnapshotSavedNotice() {
    let time = DateFormatter.snapshotConfirmationTime.string(from: Date())
    snapshotNotice = language.text(
      "Snapshot saved at \(time) · \(snapshots.count) total",
      "Снимок сохранён в \(time) · всего \(snapshots.count)"
    )
  }

  func clearSnapshots() {
    do {
      try snapshotStore.clear()
      snapshots = []
      weeklyThresholdNotifier.resetForecastWarnings()
      snapshotNotice = language.text(
        "Snapshot history cleared",
        "История снимков очищена"
      )
    } catch {
      snapshotNotice = language.text(
        "Could not clear snapshots: \(error.localizedDescription)",
        "Не удалось очистить снимки: \(error.localizedDescription)"
      )
    }
  }

  func testNotifications() async {
    let state = await weeklyThresholdNotifier.requestAccessAndSendTest(language: language)
    notificationAccess = state
    if state == .denied,
      let url = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
      )
    {
      NSWorkspace.shared.open(url)
    }
  }

  private func updateOfficialServiceState(
    _ state: OfficialServiceState?,
    for provider: Provider
  ) {
    switch provider {
    case .codex:
      codexOfficialServiceState = state
    case .claude:
      claudeOfficialServiceState = state
    }
    weeklyThresholdNotifier.observeProviderStatus(
      state,
      provider: provider,
      language: language
    )
  }

  func forecast(for bucket: ForecastBucket) -> UsageForecast? {
    guard snapshotsEnabled else { return nil }
    let points: [UsageForecaster.Point]
    let current: Double?
    let resetAt: Date?

    switch bucket {
    case .codex:
      points = snapshots.compactMap { snapshot in
        snapshot.codexWeeklyRemaining.map {
          UsageForecaster.Point(date: snapshot.capturedAt, remainingPercent: $0)
        }
      }
      current = usage.codexIssue == nil ? usage.codexWeekly?.remainingPercent : nil
      resetAt = usage.codexWeekly?.resetsAt
    case .claude:
      points = snapshots.compactMap { snapshot in
        snapshot.claudeWeeklyRemaining(for: selectedClaudeAccount).map {
          UsageForecaster.Point(date: snapshot.capturedAt, remainingPercent: $0)
        }
      }
      current = usage.claudeIssue == nil ? usage.claudeWeekly?.remainingPercent : nil
      resetAt = usage.claudeWeekly?.resetsAt
    case .fable:
      points = snapshots.compactMap { snapshot in
        snapshot.claudeFableRemaining(for: selectedClaudeAccount).map {
          UsageForecaster.Point(date: snapshot.capturedAt, remainingPercent: $0)
        }
      }
      current = usage.claudeIssue == nil ? usage.claudeFable?.remainingPercent : nil
      resetAt = usage.claudeFable?.resetsAt
    }

    return UsageForecaster.forecast(
      points: points,
      currentRemainingPercent: current,
      resetAt: resetAt
    )
  }

  func history(for bucket: ForecastBucket, now: Date = Date()) -> UsageHistorySeries {
    let cutoff = now.addingTimeInterval(-WeeklyPacing.duration)
    let points: [UsageHistorySeries.Point]
    let current: Double?
    let resetAt: Date?

    switch bucket {
    case .codex:
      points = snapshots.compactMap { snapshot in
        snapshot.codexWeeklyRemaining.map {
          UsageHistorySeries.Point(
            date: snapshot.capturedAt,
            remainingPercent: $0,
            origin: snapshot.origin,
            isCurrent: false
          )
        }
      }
      current = usage.codexIssue == nil ? usage.codexWeekly?.remainingPercent : nil
      resetAt = usage.codexWeekly?.resetsAt
    case .claude:
      points = snapshots.compactMap { snapshot in
        snapshot.claudeWeeklyRemaining(for: selectedClaudeAccount).map {
          UsageHistorySeries.Point(
            date: snapshot.capturedAt,
            remainingPercent: $0,
            origin: snapshot.origin,
            isCurrent: false
          )
        }
      }
      current = usage.claudeIssue == nil ? usage.claudeWeekly?.remainingPercent : nil
      resetAt = usage.claudeWeekly?.resetsAt
    case .fable:
      points = snapshots.compactMap { snapshot in
        snapshot.claudeFableRemaining(for: selectedClaudeAccount).map {
          UsageHistorySeries.Point(
            date: snapshot.capturedAt,
            remainingPercent: $0,
            origin: snapshot.origin,
            isCurrent: false
          )
        }
      }
      current = usage.claudeIssue == nil ? usage.claudeFable?.remainingPercent : nil
      resetAt = usage.claudeFable?.resetsAt
    }

    var visible =
      points
      .filter { $0.date >= cutoff && $0.date <= now }
      .sorted { $0.date < $1.date }
    if let current {
      visible.append(
        UsageHistorySeries.Point(
          date: now,
          remainingPercent: current,
          origin: nil,
          isCurrent: true
        )
      )
    }
    return UsageHistorySeries(points: visible, resetAt: resetAt)
  }

  private func scheduleRefreshTimer() {
    refreshTimer?.invalidate()
    refreshTimer = nil
    guard
      AutomaticPollingPolicy.shouldRun(
        isEnabled: automaticPollingEnabled,
        isSystemSleeping: isSystemSleeping
      )
    else {
      nextRefreshAt = nil
      return
    }
    nextRefreshAt = Date().addingTimeInterval(Self.refreshInterval)
    refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: false) {
      [weak self] _ in
      Task { @MainActor in
        await self?.refresh()
      }
    }
  }

  private func scheduleRetryIfNeeded(errors: [Error]) {
    retryTimer?.invalidate()
    retryTimer = nil
    let rateLimitDelays = errors.compactMap(RateLimitRetryPolicy.delay(for:))
    if let delay = rateLimitDelays.max() {
      rateLimitBlockedUntil = Date().addingTimeInterval(delay)
      consecutiveTransientFailures = 0
      guard
        AutomaticPollingPolicy.shouldRun(
          isEnabled: automaticPollingEnabled,
          isSystemSleeping: isSystemSleeping
        )
      else {
        return
      }
      scheduleRetry(after: delay)
      return
    }
    rateLimitBlockedUntil = nil

    guard
      AutomaticPollingPolicy.shouldRun(
        isEnabled: automaticPollingEnabled,
        isSystemSleeping: isSystemSleeping
      )
    else {
      return
    }
    let hasRetryableFailure = errors.contains(where: isRetryable)
    guard hasRetryableFailure else {
      consecutiveTransientFailures = 0
      return
    }

    let index = min(consecutiveTransientFailures, Self.retryDelays.count - 1)
    let delay = Self.retryDelays[index]
    consecutiveTransientFailures += 1
    scheduleRetry(after: delay)
  }

  private func scheduleRetry(after delay: TimeInterval) {
    refreshTimer?.invalidate()
    refreshTimer = nil
    nextRefreshAt = Date().addingTimeInterval(delay)
    retryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) {
      [weak self] _ in
      Task { @MainActor [weak self] in
        await self?.refresh()
      }
    }
  }

  private func canStartRefresh(at now: Date) -> Bool {
    if let rateLimitBlockedUntil, now < rateLimitBlockedUntil {
      return false
    }
    guard let lastRefreshAttemptAt else { return true }
    return now.timeIntervalSince(lastRefreshAttemptAt)
      >= Self.interactiveRefreshCooldown
  }

  private func scheduleSnapshotTimer() {
    snapshotTimer?.invalidate()
    snapshotTimer = nil
    guard
      snapshotsEnabled,
      snapshotInterval != .automatic,
      AutomaticPollingPolicy.shouldRun(
        isEnabled: automaticPollingEnabled,
        isSystemSleeping: isSystemSleeping
      )
    else {
      return
    }
    snapshotTimer = Timer.scheduledTimer(withTimeInterval: snapshotInterval.seconds, repeats: true)
    {
      [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        await self.refresh()
        self.saveSnapshot(showConfirmation: false)
      }
    }
  }

  private func stopAutomaticTimers() {
    refreshTimer?.invalidate()
    refreshTimer = nil
    retryTimer?.invalidate()
    retryTimer = nil
    snapshotTimer?.invalidate()
    snapshotTimer = nil
    nextRefreshAt = nil
  }

  private func observeForecastWarnings() {
    guard snapshotsEnabled, weeklyGhostEnabled else { return }
    weeklyThresholdNotifier.observeForecasts(
      codex: forecast(for: .codex),
      codexResetAt: usage.codexWeekly?.resetsAt,
      claude: forecast(for: .claude),
      claudeResetAt: usage.claudeWeekly?.resetsAt,
      fable: forecast(for: .fable),
      fableResetAt: usage.claudeFable?.resetsAt,
      language: language
    )
  }

  private func persistUsageCache() {
    var cache = usageCacheStore.load() ?? UsageCache()
    cache.codexWeekly = usage.codexWeekly
    cache.codexResetCredits = usage.codexResetCredits
    cache.cursorModels = usage.cursorModels
    cache.cursorOtherModels = usage.cursorOtherModels
    cache.codexUpdatedAt = codexLastSuccessAt
    cache.cursorUpdatedAt = cursorLastSuccessAt
    switch selectedClaudeAccount {
    case .main:
      cache.claudeSession = usage.claudeSession
      cache.claudeWeekly = usage.claudeWeekly
      cache.claudeFable = usage.claudeFable
      cache.claudeBankedResets = usage.claudeBankedResets
      cache.claudeUpdatedAt = claudeLastSuccessAt
    case .alt:
      cache.claudeAltSession = usage.claudeSession
      cache.claudeAltWeekly = usage.claudeWeekly
      cache.claudeAltFable = usage.claudeFable
      cache.claudeAltBankedResets = usage.claudeBankedResets
      cache.claudeAltUpdatedAt = claudeLastSuccessAt
    }
    try? usageCacheStore.save(cache)
  }

  private func applyClaudeCache(
    _ cache: UsageCache?,
    profile: ClaudeAccountProfile
  ) {
    switch profile {
    case .main:
      usage.claudeSession = cache?.claudeSession
      usage.claudeWeekly = cache?.claudeWeekly
      usage.claudeFable = cache?.claudeFable
      usage.claudeBankedResets = cache?.claudeBankedResets ?? []
      claudeLastSuccessAt = cache?.claudeUpdatedAt
    case .alt:
      usage.claudeSession = cache?.claudeAltSession
      usage.claudeWeekly = cache?.claudeAltWeekly
      usage.claudeFable = cache?.claudeAltFable
      usage.claudeBankedResets = cache?.claudeAltBankedResets ?? []
      claudeLastSuccessAt = cache?.claudeAltUpdatedAt
    }
    usage.claudeIssue = nil
    usage.refreshedAt = [
      codexLastSuccessAt,
      claudeLastSuccessAt,
      ProviderConfiguration.cursorEnabled ? cursorLastSuccessAt : nil,
    ]
      .compactMap { $0 }
      .max()
  }

  private func capture<T: Sendable>(
    _ operation: @escaping @Sendable () async throws -> T
  ) async -> Result<T, Error> {
    do {
      return .success(try await operation())
    } catch {
      return .failure(error)
    }
  }

  private func isRetryable(_ error: Error) -> Bool {
    if error is URLError {
      return true
    }
    return (error as? LimitBarError)?.isRetryable == true
  }

  private func errorMessage(_ error: Error) -> String {
    if let error = error as? LimitBarError {
      return error.message(language: language)
    }
    if error is URLError {
      return language.text("Network unavailable", "Нет подключения к сети")
    }
    return error.localizedDescription
  }

  private func providerIssue(
    for error: Error?,
    officialState: OfficialServiceState?
  ) -> ProviderIssue? {
    guard let error else { return nil }
    return ProviderIssue(
      kind: ProviderIssueClassifier.kind(for: error),
      detail: errorMessage(error),
      officialServiceState: ProviderIssueClassifier.shouldCheckOfficialStatus(
        for: error
      ) ? officialState : nil
    )
  }

}

extension Result {
  fileprivate var successValue: Success? {
    guard case .success(let value) = self else { return nil }
    return value
  }

  fileprivate var failureValue: Failure? {
    guard case .failure(let error) = self else { return nil }
    return error
  }
}

extension DateFormatter {
  static let snapshotConfirmationTime: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = .current
    formatter.dateStyle = .none
    formatter.timeStyle = .medium
    return formatter
  }()
}
