import Foundation
import Testing
@testable import LimitBar

@Suite("Weekly limit thresholds")
struct WeeklyLimitThresholdTests {
    @Test
    func exposesSixSeventhBoundaries() {
        #expect(WeeklyLimitThresholds.boundaries.count == 6)
        #expect(abs(WeeklyLimitThresholds.boundaries[0].remainingPercent - 85.714) < 0.001)
        #expect(abs(WeeklyLimitThresholds.boundaries[5].remainingPercent - 14.286) < 0.001)
    }

    @Test
    func reportsEveryBoundaryCrossedDownward() {
        let crossed = WeeklyLimitThresholds.crossed(from: 88, to: 54)

        #expect(crossed.map(\.consumedParts) == [1, 2, 3])
    }

    @Test
    func ignoresFirstDirectionAfterWeeklyReset() {
        let crossed = WeeklyLimitThresholds.crossed(from: 12, to: 100)

        #expect(crossed.isEmpty)
    }

    @Test
    func supportsZeroToSixVisualTicks() {
        #expect(WeeklyBarTicks.remainingPercents(count: 0).isEmpty)
        #expect(WeeklyBarTicks.remainingPercents(count: 6).count == 6)
        #expect(
            abs(
                WeeklyBarTicks.remainingPercents(count: 6)[0]
                    - WeeklyLimitThresholds.boundaries[0].remainingPercent
            ) < 0.001
        )
    }

    @Test
    func mapsOneToSevenWorkdaysToZeroToSixBoundaries() {
        #expect(WeeklyWorkSchedule.boundaryCount(forWorkdayCount: 1) == 0)
        #expect(WeeklyWorkSchedule.boundaryCount(forWorkdayCount: 7) == 6)
        #expect(WeeklyWorkSchedule.workdayCount(forBoundaryCount: 0) == 1)
        #expect(WeeklyWorkSchedule.workdayCount(forBoundaryCount: 6) == 7)
    }

    @Test
    func oneWorkdayHasNoIntermediateBoundaryOrNotification() {
        let boundaryCount = WeeklyWorkSchedule.boundaryCount(forWorkdayCount: 1)

        #expect(WeeklyBarTicks.remainingPercents(count: boundaryCount).isEmpty)
        #expect(
            WeeklyLimitThresholds.crossed(
                from: 100,
                to: 0,
                boundaryCount: boundaryCount
            ).isEmpty
        )
    }

    @Test
    func customCountChangesBothVisualAndNotificationBoundaries() {
        let visual = WeeklyBarTicks.remainingPercents(count: 2)
        let crossed = WeeklyLimitThresholds.crossed(
            from: 80,
            to: 30,
            boundaryCount: 2
        )

        #expect(visual.count == 2)
        #expect(abs(visual[0] - 66.667) < 0.001)
        #expect(crossed.map(\.consumedParts) == [1, 2])
        #expect(crossed.allSatisfy { $0.totalParts == 3 })
    }

    @Test
    func reportsDistanceToNextBoundaryInConsumptionDirection() {
        let distance = WeeklyLimitThresholds.distanceToNextBoundary(
            from: 46,
            boundaryCount: 6
        )

        #expect(abs((distance ?? 0) - 3.143) < 0.001)
        #expect(
            WeeklyLimitThresholds.distanceToNextBoundary(
                from: 10,
                boundaryCount: 6
            ) == nil
        )
    }

    @Test
    func weeklyPacingUsesTimeUntilReset() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let halfwayReset = now.addingTimeInterval(3.5 * 24 * 60 * 60)

        let ideal = WeeklyPacing.idealRemainingPercent(resetAt: halfwayReset, now: now)

        #expect(ideal == 50)
        #expect(WeeklyPacing.idealRemainingPercent(resetAt: nil, now: now) == nil)
    }

    @Test
    func weeklyPacingProvidesTheCurrentDailyAllowanceUpFront() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration)

        let floor = WeeklyPacing.allowanceFloorRemainingPercent(
            resetAt: resetAt,
            now: now
        )

        #expect(abs((floor ?? 0) - 85.714) < 0.001)
    }

    @Test
    func weeklyPacingAdvancesAllowanceAtTheNextDayBoundary() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration)
        let afterOneDay = now.addingTimeInterval(WeeklyPacing.duration / 7)

        let floor = WeeklyPacing.allowanceFloorRemainingPercent(
            resetAt: resetAt,
            now: afterOneDay
        )

        #expect(abs((floor ?? 0) - 71.429) < 0.001)
    }

    @Test
    func weeklyPacingDistinguishesOverspendAndReserveAgainstDailyAllowance() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration)

        let overspent = WeeklyPacing.comparison(
            actualRemainingPercent: 80,
            resetAt: resetAt,
            now: now
        )
        let reserve = WeeklyPacing.comparison(
            actualRemainingPercent: 99,
            resetAt: resetAt,
            now: now
        )

        #expect(overspent?.isOverspent == true)
        #expect(abs((overspent?.deltaPercentagePoints ?? 0) - 5.714) < 0.001)
        #expect(reserve?.isOverspent == false)
        #expect(abs((reserve?.deltaPercentagePoints ?? 0) - 13.286) < 0.001)
    }

    @Test
    func weeklyPacingUsesConfiguredBoundaryCount() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration)

        let twoParts = WeeklyPacing.allowanceFloorRemainingPercent(
            resetAt: resetAt,
            boundaryCount: 1,
            now: now
        )
        let fourParts = WeeklyPacing.allowanceFloorRemainingPercent(
            resetAt: resetAt,
            boundaryCount: 3,
            now: now
        )

        #expect(twoParts == 50)
        #expect(fourParts == 75)
    }

    @Test
    func pacingMarkersStopGlowingAfterTheirOwnTargetIsMissed() {
        #expect(
            WeeklyPacing.hasMissedTarget(
                actualRemainingPercent: 67,
                targetRemainingPercent: 71
            )
        )
        #expect(
            !WeeklyPacing.hasMissedTarget(
                actualRemainingPercent: 72,
                targetRemainingPercent: 71
            )
        )
        #expect(
            !WeeklyPacing.hasMissedTarget(
                actualRemainingPercent: nil,
                targetRemainingPercent: 71
            )
        )
    }

    @Test
    func weeklyPacingClassifiesBelowWithinAndAheadOfTheCurrentCorridor() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration / 2)

        let below = WeeklyPacing.corridor(
            actualRemainingPercent: 40,
            resetAt: resetAt,
            now: now
        )
        let within = WeeklyPacing.corridor(
            actualRemainingPercent: 45,
            resetAt: resetAt,
            now: now
        )
        let ahead = WeeklyPacing.corridor(
            actualRemainingPercent: 60,
            resetAt: resetAt,
            now: now
        )

        if case .below(let deltaPercentagePoints) = below?.position {
            #expect(abs(deltaPercentagePoints - 2.857) < 0.001)
        } else {
            Issue.record("Expected usage below the pacing corridor")
        }
        #expect(within?.position == .within)
        if case .ahead(let deltaPercentagePoints) = ahead?.position {
            #expect(deltaPercentagePoints == 10)
        } else {
            Issue.record("Expected usage ahead of the real-time target")
        }
    }

    @Test
    func subPointReserveAtTheRealtimeMarkerStaysWithinCorridor() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let resetAt = now.addingTimeInterval(WeeklyPacing.duration / 2)

        let atMarker = WeeklyPacing.corridor(
            actualRemainingPercent: 50.4,
            resetAt: resetAt,
            now: now
        )

        #expect(atMarker?.position == .within)
    }

    @Test
    func pacingCorridorTextExplainsAllThreeStates() {
        let below = WeeklyPacing.Corridor(
            allowanceFloorRemainingPercent: 57,
            realTimeIdealRemainingPercent: 71,
            position: .below(deltaPercentagePoints: 8)
        )
        let within = WeeklyPacing.Corridor(
            allowanceFloorRemainingPercent: 57,
            realTimeIdealRemainingPercent: 71,
            position: .within
        )
        let ahead = WeeklyPacing.Corridor(
            allowanceFloorRemainingPercent: 57,
            realTimeIdealRemainingPercent: 71,
            position: .ahead(deltaPercentagePoints: 4)
        )

        #expect(
            PacingCorridorText.detail(
                corridor: below,
                displayMode: .remaining,
                language: .russian
            ) == "Коридор 57–71% · ниже на 8 п.п."
        )
        #expect(
            PacingCorridorText.detail(
                corridor: within,
                displayMode: .remaining,
                language: .russian
            ) == "В коридоре 57–71%"
        )
        #expect(
            PacingCorridorText.detail(
                corridor: ahead,
                displayMode: .remaining,
                language: .russian
            ) == "Цель 71% · запас 4 п.п."
        )
    }
}
