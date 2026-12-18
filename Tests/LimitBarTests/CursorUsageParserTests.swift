import Foundation
import Testing
@testable import LimitBar

@Suite("Cursor usage parser")
struct CursorUsageParserTests {
  @Test
  func parsesCurrentBillingPeriodBuckets() throws {
    let data = Data(
      """
      {
        "billingCycleStart": "1783082755000",
        "billingCycleEnd": "1785761155000",
        "planUsage": {
          "autoPercentUsed": 20.707142857142856,
          "apiPercentUsed": 100,
          "totalPercentUsed": 41.083333333333336
        },
        "enabled": true
      }
      """.utf8
    )

    let result = try CursorUsageParser.parse(data)

    #expect(result.cursorModels.usedPercent == 20.707142857142856)
    #expect(result.cursorModels.remainingPercent == 79.29285714285714)
    #expect(result.otherModels.usedPercent == 100)
    #expect(
      result.cursorModels.resetsAt
        == Date(timeIntervalSince1970: 1_785_761_155)
    )
  }

  @Test
  func rejectsDisabledUsage() {
    let data = Data(
      """
      {
        "billingCycleEnd": "1785761155000",
        "planUsage": {
          "autoPercentUsed": 20,
          "apiPercentUsed": 30
        },
        "enabled": false
      }
      """.utf8
    )

    #expect(throws: LimitBarError.self) {
      try CursorUsageParser.parse(data)
    }
  }
}
