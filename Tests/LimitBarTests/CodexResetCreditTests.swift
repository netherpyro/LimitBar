import Foundation
import Testing
@testable import LimitBar

@Suite("Codex banked resets")
struct CodexResetCreditTests {
  @Test
  func parsesOnlyAvailableCreditsInExpiryOrder() throws {
    let data = Data(
      """
      {
        "rateLimits": {
          "primary": {
            "usedPercent": 3,
            "windowDurationMins": 10080,
            "resetsAt": 1796063532
          },
          "secondary": null
        },
        "rateLimitResetCredits": {
          "availableCount": 2,
          "credits": [
            {
              "id": "later",
              "resetType": "codexRateLimits",
              "status": "available",
              "grantedAt": 1794523324,
              "expiresAt": 1797115324,
              "title": "Full reset",
              "description": "Granted reset"
            },
            {
              "id": "used",
              "resetType": "codexRateLimits",
              "status": "consumed",
              "grantedAt": 1793477922,
              "expiresAt": 1796069922,
              "title": "Full reset",
              "description": "Granted reset"
            },
            {
              "id": "first",
              "resetType": "codexRateLimits",
              "status": "available",
              "grantedAt": 1793573234,
              "expiresAt": 1796165234,
              "title": "Full reset",
              "description": "Granted reset"
            }
          ]
        }
      }
      """.utf8
    )

    let result = try CodexUsageParser.parse(data)

    #expect(result.weekly.usedPercent == 3)
    #expect(result.resetCredits?.map(\.id) == ["first", "later"])
  }

  @Test
  func firstObservationEstablishesBaselineWithoutNotification() {
    let result = CodexResetCreditNotificationPolicy.observe(
      currentIDs: ["one", "two"],
      rememberedIDs: nil
    )

    #expect(result.newIDs.isEmpty)
    #expect(result.rememberedIDs == ["one", "two"])
  }

  @Test
  func reportsOnlyPreviouslyUnseenCredits() {
    let result = CodexResetCreditNotificationPolicy.observe(
      currentIDs: ["old", "new"],
      rememberedIDs: ["old", "spent"]
    )

    #expect(result.newIDs == ["new"])
    #expect(result.rememberedIDs == ["old", "new", "spent"])
  }

  @Test
  func reappearingCreditDoesNotNotifyAgain() {
    let result = CodexResetCreditNotificationPolicy.observe(
      currentIDs: ["known"],
      rememberedIDs: ["known", "other"]
    )

    #expect(result.newIDs.isEmpty)
  }
}
