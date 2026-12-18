import Testing
@testable import LimitBar

@Suite("Automatic polling")
struct AutomaticPollingTests {
    @Test
    func runsOnlyWhenEnabledAndAwake() {
        #expect(
            AutomaticPollingPolicy.shouldRun(
                isEnabled: true,
                isSystemSleeping: false
            )
        )
        #expect(
            !AutomaticPollingPolicy.shouldRun(
                isEnabled: false,
                isSystemSleeping: false
            )
        )
        #expect(
            !AutomaticPollingPolicy.shouldRun(
                isEnabled: true,
                isSystemSleeping: true
            )
        )
    }
}
