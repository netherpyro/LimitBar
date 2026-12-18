import Foundation
import Testing

@testable import LimitBar

@Suite("Provider diagnostics")
struct ProviderDiagnosticsTests {
  @Test
  func keepsCursorCodeDisabledFromPresentationAndPolling() {
    #expect(!ProviderConfiguration.cursorEnabled)
  }

  @Test
  func incidentUnderlineAlternatesBetweenLowAndHighPoints() {
    let points = IncidentUnderlineGeometry.points(at: 10, width: 24)

    #expect(points.first?.x == 14)
    #expect(points.last?.x == 30)
    #expect(points.count > 4)
    #expect(Set(points.map(\.y)).count == 2)
    for (first, second) in zip(points, points.dropFirst()) {
      #expect(first.y != second.y)
    }
  }

  @Test
  func classifiesAuthenticationAndRateLimits() {
    #expect(
      ProviderIssueClassifier.kind(
        for: LimitBarError.notAuthenticated("Claude Code")
      ) == .authentication
    )
    #expect(
      ProviderIssueClassifier.kind(
        for: LimitBarError.credentialsLocked("Claude Code")
      ) == .credentialAccess
    )
    #expect(
      ProviderIssueClassifier.kind(
        for: LimitBarError.credentialTimeout("Cursor")
      ) == .localClient
    )
    #expect(
      ProviderIssueClassifier.kind(
        for: LimitBarError.http(429, retryAfter: nil)
      ) == .rateLimited
    )
  }

  @Test
  func distinguishesOfflineFromProviderTimeout() {
    #expect(
      ProviderIssueClassifier.kind(
        for: URLError(.notConnectedToInternet)
      ) == .offline
    )
    #expect(
      ProviderIssueClassifier.kind(
        for: URLError(.timedOut)
      ) == .providerUnavailable
    )
  }

  @Test
  func checksOfficialStatusOnlyForRemoteAvailabilityFailures() {
    #expect(
      ProviderIssueClassifier.shouldCheckOfficialStatus(
        for: LimitBarError.http(503, retryAfter: nil)
      )
    )
    #expect(
      !ProviderIssueClassifier.shouldCheckOfficialStatus(
        for: LimitBarError.rpcClosed
      )
    )
  }

  @Test
  func parsesRetryAfterSecondsAndDate() {
    let now = Date(timeIntervalSince1970: 784_111_200)
    #expect(RetryAfterParser.delay(from: "120", now: now) == 120)
    #expect(
      RetryAfterParser.delay(
        from: "Thu, 07 Nov 2024 12:02:00 GMT",
        now: Date(timeIntervalSince1970: 1_730_980_800)
      ) == 120
    )
  }

  @Test
  func rateLimitUsesProviderDelayOrFiveMinuteFallback() {
    #expect(
      RateLimitRetryPolicy.delay(
        for: LimitBarError.http(429, retryAfter: 42)
      ) == 42
    )
    #expect(
      RateLimitRetryPolicy.delay(
        for: LimitBarError.http(429, retryAfter: nil)
      ) == 300
    )
    #expect(
      RateLimitRetryPolicy.delay(
        for: LimitBarError.http(503, retryAfter: nil)
      ) == nil
    )
  }

  @Test
  func extractsProviderHTTPStatusFromCodexRPCError() {
    #expect(
      CodexRPCErrorParser.httpStatus(
        from:
          "failed to fetch codex rate limits: GET https://chatgpt.com/backend-api/wham/usage failed: 503 Service Unavailable"
      ) == 503
    )
    #expect(
      CodexRPCErrorParser.httpStatus(
        from: "GET https://chatgpt.com/backend-api/wham/usage failed: 500 Internal Server Error"
      ) == 500
    )
    #expect(
      CodexRPCErrorParser.httpStatus(
        from: "account/rateLimits/read failed without an HTTP response"
      ) == nil
    )
  }

  @Test
  func operationalStatusDoesNotClaimTheFailingEndpointWorks() {
    #expect(
      OfficialServiceState.operational.title(language: .english)
        == "Official status: no incident reported"
    )
    #expect(
      OfficialServiceState.operational.title(language: .russian)
        == "Официальный статус: инцидент не объявлен"
    )
  }

  @Test
  func mapsAllStatusPageIndicatorsToVisibleSeverity() {
    #expect(ProviderStatusIndicatorParser.state(for: "none") == .operational)
    #expect(ProviderStatusIndicatorParser.state(for: "minor") == .degraded)
    #expect(ProviderStatusIndicatorParser.state(for: "major") == .outage)
    #expect(ProviderStatusIndicatorParser.state(for: "critical") == .outage)
    #expect(ProviderStatusIndicatorParser.state(for: "unknown") == nil)
    #expect(OfficialServiceState.operational.incidentTitle(language: .russian) == nil)
    #expect(
      OfficialServiceState.degraded.incidentTitle(language: .russian)
        == "Деградация"
    )
    #expect(
      OfficialServiceState.outage.incidentTitle(language: .english)
        == "Outage"
    )
  }

  @Test
  func parsesProviderStatusReport() throws {
    let parsed = try ProviderStatusReportParser.parse(
      Data(
        """
        {
          "status": {"indicator": "minor"}
        }
        """.utf8
      )
    )
    let report = try #require(parsed)

    #expect(report.state == .degraded)
  }

  @Test
  func classifiesEveryProviderStatusTransitionDirection() {
    #expect(
      ProviderStatusTransition.direction(
        from: .operational,
        to: .degraded
      ) == .worsened
    )
    #expect(
      ProviderStatusTransition.direction(
        from: .degraded,
        to: .outage
      ) == .worsened
    )
    #expect(
      ProviderStatusTransition.direction(
        from: .outage,
        to: .degraded
      ) == .improved
    )
    #expect(
      ProviderStatusTransition.direction(
        from: .degraded,
        to: .operational
      ) == .improved
    )
    #expect(
      ProviderStatusTransition.direction(
        from: .operational,
        to: .operational
      ) == nil
    )
  }
}
