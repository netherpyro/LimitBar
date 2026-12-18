import Foundation
import Testing
@testable import LimitBar

@Suite("Usage forecast")
struct UsageForecastTests {
    @Test
    func extendsChartDomainToForecastWhenProviderOmitsResetTime() {
        let now = Date(timeIntervalSinceReferenceDate: 50_000)
        let forecastEnd = now.addingTimeInterval(36 * 3_600)
        let forecast = UsageForecast(
            outcome: .depletes(at: forecastEnd),
            consumedPercentagePointsPerHour: 2,
            projection: [
                UsageForecast.ProjectionPoint(
                    date: now,
                    remainingPercent: 100,
                    lowerRemainingPercent: 100,
                    upperRemainingPercent: 100
                ),
                UsageForecast.ProjectionPoint(
                    date: forecastEnd,
                    remainingPercent: 0,
                    lowerRemainingPercent: 0,
                    upperRemainingPercent: 10
                ),
            ]
        )

        let domain = UsageChartDomain.resolve(
            resetAt: nil,
            forecast: forecast,
            now: now
        )

        #expect(domain.start == now.addingTimeInterval(-UsageForecaster.lookback))
        #expect(domain.end == forecastEnd)
    }

    @Test
    func predictsDepletionFromRecentTrend() {
        let now = Date(timeIntervalSinceReferenceDate: 100_000)
        let points = [
            UsageForecaster.Point(
                date: now.addingTimeInterval(-3 * 3_600),
                remainingPercent: 80
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-2 * 3_600),
                remainingPercent: 70
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-1 * 3_600),
                remainingPercent: 60
            ),
        ]

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: 50,
            resetAt: now.addingTimeInterval(24 * 3_600),
            now: now
        )

        guard case let .depletes(at)? = forecast?.outcome else {
            Issue.record("Expected depletion forecast")
            return
        }
        #expect(abs(at.timeIntervalSince(now) - 5 * 3_600) < 1)
    }

    @Test
    func waitsForTwoHoursOfHistory() {
        let now = Date(timeIntervalSinceReferenceDate: 100_000)
        let points = [
            UsageForecaster.Point(
                date: now.addingTimeInterval(-30 * 60),
                remainingPercent: 80
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-15 * 60),
                remainingPercent: 70
            ),
        ]

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: 60,
            resetAt: nil,
            now: now
        )

        #expect(forecast == nil)
    }

    @Test
    func discardsPreResetSamplesAfterUnexpectedUpwardJump() {
        let now = Date(timeIntervalSinceReferenceDate: 200_000)
        let points = [
            UsageForecaster.Point(
                date: now.addingTimeInterval(-6 * 3_600),
                remainingPercent: 30
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-5 * 3_600),
                remainingPercent: 10
            ),
            // Unscheduled/manual reset: the remaining percentage jumps up.
            UsageForecaster.Point(
                date: now.addingTimeInterval(-4 * 3_600),
                remainingPercent: 100
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-3 * 3_600),
                remainingPercent: 99
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-2 * 3_600),
                remainingPercent: 98
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-1 * 3_600),
                remainingPercent: 97
            ),
        ]

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: 96,
            resetAt: now.addingTimeInterval(4 * 24 * 3_600),
            now: now
        )

        #expect(abs((forecast?.consumedPercentagePointsPerHour ?? 0) - 1) < 0.01)
    }

    @Test
    func usesPreviousWindowRateWhileNewWindowIsStillCollectingHistory() {
        let now = Date(timeIntervalSinceReferenceDate: 250_000)
        let points = [
            UsageForecaster.Point(
                date: now.addingTimeInterval(-5 * 3_600),
                remainingPercent: 70
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-4 * 3_600),
                remainingPercent: 60
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-3 * 3_600),
                remainingPercent: 50
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-15 * 60),
                remainingPercent: 100
            ),
        ]

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: 100,
            resetAt: now.addingTimeInterval(7 * 24 * 3_600),
            now: now
        )

        #expect(abs((forecast?.consumedPercentagePointsPerHour ?? 0) - 10) < 0.01)
        #expect((forecast?.projection.count ?? 0) > 2)
    }

    @Test
    func exposesAnUncertaintyBandForBurstyUsage() {
        let now = Date(timeIntervalSinceReferenceDate: 300_000)
        let points = [
            UsageForecaster.Point(
                date: now.addingTimeInterval(-4 * 3_600),
                remainingPercent: 90
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-3 * 3_600),
                remainingPercent: 90
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-2 * 3_600),
                remainingPercent: 80
            ),
            UsageForecaster.Point(
                date: now.addingTimeInterval(-1 * 3_600),
                remainingPercent: 80
            ),
        ]

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: 70,
            resetAt: now.addingTimeInterval(24 * 3_600),
            now: now
        )

        guard let last = forecast?.projection.last else {
            Issue.record("Expected a projection")
            return
        }
        #expect(last.upperRemainingPercent > last.lowerRemainingPercent)
    }

    @Test
    func countsLongUnchangedIntervalsAsConfirmedIdleTime() {
        let start = Date(timeIntervalSinceReferenceDate: 400_000)
        let activeNow = start.addingTimeInterval(3 * 3_600)
        let activePoints = [
            UsageForecaster.Point(date: start, remainingPercent: 100),
            UsageForecaster.Point(
                date: start.addingTimeInterval(90 * 60),
                remainingPercent: 95
            ),
        ]
        let activeForecast = UsageForecaster.forecast(
            points: activePoints,
            currentRemainingPercent: 91,
            resetAt: activeNow.addingTimeInterval(6 * 24 * 3_600),
            now: activeNow
        )

        let idleNow = activeNow.addingTimeInterval(8 * 3_600)
        let idlePoints = activePoints + [
            UsageForecaster.Point(date: activeNow, remainingPercent: 91)
        ]
        let idleForecast = UsageForecaster.forecast(
            points: idlePoints,
            currentRemainingPercent: 91,
            resetAt: idleNow.addingTimeInterval(5 * 24 * 3_600),
            now: idleNow
        )

        let activeRate = activeForecast?.consumedPercentagePointsPerHour ?? 0
        let idleRate = idleForecast?.consumedPercentagePointsPerHour ?? 0
        #expect(activeRate > 0)
        #expect(idleRate > 0)
        #expect(idleRate < activeRate)
    }

    @Test
    func learnsDailyRhythmAfterAWeek() {
        let now = Date(timeIntervalSinceReferenceDate: 2_000_000)
        var points: [UsageForecaster.Point] = []
        var remaining = 100.0
        for hour in stride(from: 8 * 24, through: 1, by: -1) {
            let date = now.addingTimeInterval(-Double(hour) * 3_600)
            let localHour = Calendar.current.component(.hour, from: date)
            if (9..<18).contains(localHour) {
                remaining -= 0.15
            }
            points.append(
                UsageForecaster.Point(
                    date: date,
                    remainingPercent: remaining
                )
            )
        }

        let forecast = UsageForecaster.forecast(
            points: points,
            currentRemainingPercent: remaining,
            resetAt: now.addingTimeInterval(3 * 24 * 3_600),
            now: now
        )

        #expect(forecast?.method == .dailyRhythm)
        #expect((forecast?.projection.count ?? 0) > 2)
    }
}
