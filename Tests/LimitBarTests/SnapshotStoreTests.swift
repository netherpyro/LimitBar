import Foundation
import Testing

@testable import LimitBar

@Suite("Snapshot storage")
struct SnapshotStoreTests {
  @Test
  func appendsNewestFirst() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let file = directory.appendingPathComponent("snapshots.json")
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = SnapshotStore(fileURL: file)
    var usage = CurrentUsage.empty
    usage.codexWeekly = LimitValue(usedPercent: 25, resetsAt: nil)

    let now = Date()
    let old = UsageSnapshot(
      usage: usage,
      capturedAt: now.addingTimeInterval(-100)
    )
    let new = UsageSnapshot(
      usage: usage,
      capturedAt: now
    )
    _ = try store.append(old)
    _ = try store.append(new)

    let loaded = store.load()
    #expect(loaded.map(\.capturedAt) == [new.capturedAt, old.capturedAt])
    #expect(loaded.first?.codexWeeklyRemaining == 75)
  }

  @Test
  func clearsPersistedSnapshots() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let file = directory.appendingPathComponent("snapshots.json")
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = SnapshotStore(fileURL: file)
    var usage = CurrentUsage.empty
    usage.codexWeekly = LimitValue(usedPercent: 25, resetsAt: nil)
    _ = try store.append(UsageSnapshot(usage: usage))

    try store.clear()

    #expect(store.load().isEmpty)
  }

  @Test
  func prunesSnapshotsUsingConfiguredRetention() throws {
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = SnapshotStore(fileURL: url)
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    _ = try store.append(
      snapshot(at: now.addingTimeInterval(-40 * 24 * 3_600), remaining: 80),
      retention: .forever
    )
    _ = try store.append(
      snapshot(at: now.addingTimeInterval(-10 * 24 * 3_600), remaining: 70),
      retention: .forever
    )

    let retained = try store.prune(retention: .oneMonth, now: now)

    #expect(retained.count == 1)
    #expect(retained[0].codexWeeklyRemaining == 70)
  }

  @Test
  func preservesSnapshotOriginAndDecodesLegacyRecords() throws {
    var usage = CurrentUsage.empty
    usage.codexWeekly = LimitValue(usedPercent: 25, resetsAt: nil)
    let manual = UsageSnapshot(
      usage: usage,
      origin: .manual,
      codexResetKind: .gift
    )
    let encoded = try JSONEncoder().encode(manual)
    let decoded = try JSONDecoder().decode(UsageSnapshot.self, from: encoded)
    #expect(decoded.origin == .manual)
    #expect(decoded.codexResetKind == .gift)

    var legacyObject = try #require(
      JSONSerialization.jsonObject(with: encoded) as? [String: Any]
    )
    legacyObject.removeValue(forKey: "origin")
    legacyObject.removeValue(forKey: "codexResetKind")
    legacyObject.removeValue(forKey: "claudeAccount")
    let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
    let legacy = try JSONDecoder().decode(UsageSnapshot.self, from: legacyData)
    #expect(legacy.origin == nil)
    #expect(legacy.codexResetKind == nil)
    #expect(legacy.effectiveClaudeAccount == .main)
  }

  @Test
  func keepsClaudeSnapshotsAccountScoped() {
    var usage = CurrentUsage.empty
    usage.claudeWeekly = LimitValue(usedPercent: 25, resetsAt: nil)
    let main = UsageSnapshot(usage: usage, claudeAccount: .main)
    let alt = UsageSnapshot(usage: usage, claudeAccount: .alt)

    #expect(main.claudeWeeklyRemaining(for: .main) == 75)
    #expect(main.claudeWeeklyRemaining(for: .alt) == nil)
    #expect(alt.claudeWeeklyRemaining(for: .alt) == 75)
    #expect(alt.claudeWeeklyRemaining(for: .main) == nil)
  }

  @Test
  func snapshotDeltaFollowsDisplayModeAndMarksResets() {
    #expect(
      SnapshotDelta.between(
        previousRemaining: 80,
        currentRemaining: 78.5,
        mode: .remaining
      ) == SnapshotDelta(displayedChange: -1.5, isReset: false)
    )
    #expect(
      SnapshotDelta.between(
        previousRemaining: 80,
        currentRemaining: 78.5,
        mode: .used
      ) == SnapshotDelta(displayedChange: 1.5, isReset: false)
    )
    #expect(
      SnapshotDelta.between(
        previousRemaining: 20,
        currentRemaining: 100,
        mode: .remaining
      ) == SnapshotDelta(displayedChange: 80, isReset: true)
    )
  }

  @Test
  func classifiesScheduledAndLocalCodexResets() {
    let observedAt = Date(timeIntervalSinceReferenceDate: 3_000_000)
    let previousResetAt = observedAt
    let previous = LimitValue(
      usedPercent: 70,
      resetsAt: previousResetAt
    )
    let scheduled = LimitValue(
      usedPercent: 0,
      resetsAt: previousResetAt.addingTimeInterval(WeeklyPacing.duration)
    )
    let unscheduled = LimitValue(
      usedPercent: 0,
      resetsAt: previousResetAt.addingTimeInterval(
        WeeklyPacing.duration + 2 * 60 * 60
      )
    )
    #expect(
      CodexResetKindClassifier.classify(
        previous: previous,
        current: scheduled
      ) == .automatic
    )
    #expect(
      CodexResetKindClassifier.classify(
        previous: previous,
        current: unscheduled
      ) == .manual
    )
  }

  @Test
  func inferredSessionsIgnoreHeartbeatsAndRespectConfiguredGap() throws {
    let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    let snapshots = [
      snapshot(at: start, remaining: 100),
      snapshot(
        at: start.addingTimeInterval(30 * 60),
        remaining: 95
      ),
      // Identical hourly heartbeat: no activity of its own.
      snapshot(
        at: start.addingTimeInterval(90 * 60),
        remaining: 95
      ),
      snapshot(
        at: start.addingTimeInterval(151 * 60),
        remaining: 90
      ),
    ]

    let twoHourSessions = SnapshotSessionAnalyzer.sessions(
      from: snapshots,
      inactivityGap: 2 * 60 * 60
    )
    #expect(twoHourSessions.count == 2)
    #expect(twoHourSessions[0].consumption.codexWeekly == 5)
    #expect(twoHourSessions[1].consumption.codexWeekly == 5)

    let threeHourSessions = SnapshotSessionAnalyzer.sessions(
      from: snapshots,
      inactivityGap: 3 * 60 * 60
    )
    let combined = try #require(threeHourSessions.first)
    #expect(threeHourSessions.count == 1)
    #expect(combined.consumption.codexWeekly == 10)
  }

  @Test
  func sessionConsumptionIgnoresResetAndSumsBothSides() throws {
    let start = Date(timeIntervalSinceReferenceDate: 2_000_000)
    let snapshots = [
      claudeSessionSnapshot(at: start, remaining: 100),
      claudeSessionSnapshot(
        at: start.addingTimeInterval(30 * 60),
        remaining: 34
      ),
      claudeSessionSnapshot(
        at: start.addingTimeInterval(36 * 60),
        remaining: 85
      ),
      claudeSessionSnapshot(
        at: start.addingTimeInterval(90 * 60),
        remaining: 57
      ),
    ]

    let sessions = SnapshotSessionAnalyzer.sessions(from: snapshots)
    let session = try #require(sessions.first)
    #expect(sessions.count == 1)
    #expect(session.consumption.claudeSession == 94)
  }

  private func snapshot(
    at date: Date,
    remaining: Double
  ) -> UsageSnapshot {
    UsageSnapshot(
      usage: CurrentUsage(
        codexWeekly: LimitValue(
          usedPercent: 100 - remaining,
          resetsAt: nil
        )
      ),
      capturedAt: date
    )
  }

  private func claudeSessionSnapshot(
    at date: Date,
    remaining: Double
  ) -> UsageSnapshot {
    UsageSnapshot(
      usage: CurrentUsage(
        claudeSession: LimitValue(
          usedPercent: 100 - remaining,
          resetsAt: nil
        )
      ),
      capturedAt: date
    )
  }

  private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("snapshots.json")
  }
}
