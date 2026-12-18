import Foundation
import Testing
@testable import LimitBar

@Suite("Forecast warnings")
struct ForecastWarningTests {
    @Test
    func reportsLeadTimeOnlyWhenDepletionPrecedesReset() {
        let resetAt = Date(timeIntervalSinceReferenceDate: 100_000)
        let risky = UsageForecast(
            outcome: .depletes(at: resetAt.addingTimeInterval(-3_600)),
            consumedPercentagePointsPerHour: 2
        )
        let safe = UsageForecast(
            outcome: .lastsThroughReset,
            consumedPercentagePointsPerHour: 1
        )

        #expect(
            ForecastWarningRules.leadTime(
                forecast: risky,
                resetAt: resetAt
            ) == 3_600
        )
        #expect(
            ForecastWarningRules.leadTime(
                forecast: safe,
                resetAt: resetAt
            ) == nil
        )
    }

    @Test
    func notifiesOnlyOnTransitionIntoRisk() {
        #expect(
            ForecastWarningRules.shouldNotify(
                previouslyAtRisk: false,
                leadTime: 3_600
            )
        )
        #expect(
            !ForecastWarningRules.shouldNotify(
                previouslyAtRisk: true,
                leadTime: 3_600
            )
        )
        #expect(
            !ForecastWarningRules.shouldNotify(
                previouslyAtRisk: false,
                leadTime: nil
            )
        )
    }
}
