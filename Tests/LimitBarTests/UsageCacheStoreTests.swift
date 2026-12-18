import Foundation
import Testing
@testable import LimitBar

@Suite("Last-known-good cache")
struct UsageCacheStoreTests {
    @Test
    func restoresAltSnapshotIntoAltCacheOnly() {
        var usage = CurrentUsage.empty
        usage.claudeWeekly = LimitValue(usedPercent: 30, resetsAt: nil)

        let cache = UsageCache(
            snapshot: UsageSnapshot(usage: usage, claudeAccount: .alt)
        )

        #expect(cache.claudeWeekly == nil)
        #expect(cache.claudeAltWeekly?.remainingPercent == 70)
        #expect(cache.claudeUpdatedAt == nil)
        #expect(cache.claudeAltUpdatedAt != nil)
    }

    @Test
    func persistsLimitsAndSuccessDates() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("usage-cache.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = UsageCacheStore(fileURL: file)
        let date = Date(timeIntervalSince1970: 123)
        let credit = CodexResetCredit(
            id: "reset-1",
            resetType: "codexRateLimits",
            status: "available",
            grantedAt: date,
            expiresAt: date.addingTimeInterval(3600),
            title: "Full reset",
            description: "Granted reset"
        )
        let cache = UsageCache(
            codexWeekly: LimitValue(usedPercent: 40, resetsAt: date),
            codexResetCredits: [credit],
            claudeWeekly: LimitValue(usedPercent: 20, resetsAt: date),
            claudeAltWeekly: LimitValue(usedPercent: 65, resetsAt: date),
            codexUpdatedAt: date,
            claudeUpdatedAt: date,
            claudeAltUpdatedAt: date
        )

        try store.save(cache)

        #expect(store.load() == cache)
    }
}
