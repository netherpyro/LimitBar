import Foundation
import Testing
@testable import LimitBar

@Suite("Adaptive snapshots")
struct AdaptiveSnapshotTests {
    @Test
    func capturesChangesAndHourlyHeartbeats() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let previous = snapshot(at: start, codex: 80)

        #expect(
            !AdaptiveSnapshotPolicy.shouldCapture(
                previous: previous,
                current: snapshot(
                    at: start.addingTimeInterval(14 * 60),
                    codex: 79
                )
            )
        )
        #expect(
            AdaptiveSnapshotPolicy.shouldCapture(
                previous: previous,
                current: snapshot(
                    at: start.addingTimeInterval(15 * 60),
                    codex: 79
                )
            )
        )
        #expect(
            AdaptiveSnapshotPolicy.shouldCapture(
                previous: previous,
                current: snapshot(
                    at: start.addingTimeInterval(60 * 60),
                    codex: 80
                )
            )
        )
    }

    @Test
    func capturesAndClassifiesUnexpectedResetsQuickly() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let previous = snapshot(
            at: start,
            codex: 20,
            claudeSession: 10,
            claudeWeekly: 30
        )
        let current = snapshot(
            at: start.addingTimeInterval(60),
            codex: 100,
            claudeSession: 100,
            claudeWeekly: 30
        )

        #expect(
            AdaptiveSnapshotPolicy.shouldCapture(
                previous: previous,
                current: current
            )
        )
        #expect(
            AdaptiveSnapshotPolicy.resetBuckets(
                previous: previous,
                current: current
            ) == [.codex]
        )
    }

    @Test
    func accountSwitchDoesNotCreateClaudeChangeOrReset() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let main = snapshot(
            at: start,
            codex: 80,
            claudeWeekly: 20,
            claudeAccount: .main
        )
        let alt = snapshot(
            at: start.addingTimeInterval(15 * 60),
            codex: 80,
            claudeWeekly: 95,
            claudeAccount: .alt
        )

        #expect(
            !AdaptiveSnapshotPolicy.shouldCapture(
                previous: main,
                current: alt
            )
        )
        #expect(
            AdaptiveSnapshotPolicy.resetBuckets(
                previous: main,
                current: alt
            ).isEmpty
        )
    }

    private func snapshot(
        at date: Date,
        codex: Double?,
        claudeSession: Double? = nil,
        claudeWeekly: Double? = nil,
        claudeAccount: ClaudeAccountProfile = .main
    ) -> UsageSnapshot {
        UsageSnapshot(
            usage: CurrentUsage(
                codexWeekly: codex.map {
                    LimitValue(usedPercent: 100 - $0, resetsAt: nil)
                },
                claudeSession: claudeSession.map {
                    LimitValue(usedPercent: 100 - $0, resetsAt: nil)
                },
                claudeWeekly: claudeWeekly.map {
                    LimitValue(usedPercent: 100 - $0, resetsAt: nil)
                }
            ),
            capturedAt: date,
            claudeAccount: claudeAccount
        )
    }
}
