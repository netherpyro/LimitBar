import Foundation
import Testing
@testable import LimitBar

@Suite("Claude usage parsing")
struct ClaudeUsageParserTests {
    @Test
    func placesCredentialsUnderLimitBarApplicationSupport() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let resolved = ClaudeUsageCredentialLocation.url(
            profile: .alt,
            home: home
        )
        #expect(resolved.path.hasSuffix(
            "Library/Application Support/LimitBar/Credentials/claude-alt-usage-oauth.json"
        ))
    }

    @Test
    func loadsPrivateUsageCredentialsWithProfileScope() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentialsFile = directory.appendingPathComponent("credentials.json")
        try usageCredentialsJSON.write(
            to: credentialsFile,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: credentialsFile.path
        )

        #expect(
            try ClaudeUsageCredentialsReader(url: credentialsFile)
                .load().accessToken == "access-token"
        )
    }

    @Test
    func rejectsUsageCredentialsWithBroadPermissions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentialsFile = directory.appendingPathComponent("credentials.json")
        try usageCredentialsJSON.write(
            to: credentialsFile,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: credentialsFile.path
        )

        #expect(throws: CocoaError.self) {
            try ClaudeUsageCredentialsReader(url: credentialsFile).load()
        }
    }

    @Test
    func rejectsSymlinkedUsageCredentials() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentialsFile = directory.appendingPathComponent("credentials.json")
        let link = directory.appendingPathComponent("credentials-link.json")
        try usageCredentialsJSON.write(
            to: credentialsFile,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: credentialsFile.path
        )
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: credentialsFile
        )

        #expect(throws: CocoaError.self) {
            try ClaudeUsageCredentialsReader(url: link).load()
        }
    }

    @Test
    func rejectsUsageCredentialsWithoutProfileScope() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentialsFile = directory.appendingPathComponent("credentials.json")
        try usageCredentialsJSON.replacingOccurrences(
            of: "user:profile",
            with: "user:inference"
        ).write(to: credentialsFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: credentialsFile.path
        )

        #expect(throws: CocoaError.self) {
            try ClaudeUsageCredentialsReader(url: credentialsFile).load()
        }
    }

    @Test
    func parsesOAuthRefreshResponse() throws {
        let response = try ClaudeOAuthRefresher.parse(
            Data(
                """
                {
                  "access_token": "new-access-token",
                  "refresh_token": "new-refresh-token",
                  "expires_in": 3600,
                  "refresh_token_expires_in": 86400
                }
                """.utf8
            )
        )

        #expect(response.accessToken == "new-access-token")
        #expect(response.refreshToken == "new-refresh-token")
        #expect(response.expiresIn == 3600)
        #expect(response.refreshTokenExpiresIn == 86400)
    }

    @Test
    func parsesSessionWeeklyAndFable() throws {
        let data = Data(
            """
            {
              "limits": [
                {
                  "kind": "session",
                  "group": "session",
                  "percent": 21,
                  "severity": "normal",
                  "resets_at": "2026-07-24T15:00:00Z",
                  "is_active": true
                },
                {
                  "kind": "weekly_all",
                  "group": "weekly",
                  "percent": 44.5,
                  "severity": "normal",
                  "resets_at": "2026-07-29T12:00:00Z",
                  "is_active": true
                },
                {
                  "kind": "weekly_scoped",
                  "group": "weekly",
                  "percent": 80,
                  "severity": "warning",
                  "resets_at": "2026-07-29T12:00:00Z",
                  "scope": {
                    "model": {
                      "id": "claude-fable-5",
                      "display_name": "Fable 5"
                    }
                  },
                  "is_active": true
                }
              ]
            }
            """.utf8
        )

        let result = try ClaudeUsageParser.parse(data)

        #expect(result.session?.remainingPercent == 79)
        #expect(result.weekly?.remainingPercent == 55.5)
        #expect(result.fable?.remainingPercent == 20)
        #expect(result.bankedResets == nil)
    }

    @Test
    func expandsFullAndFableResetGrantsIntoIndividualMarkers() throws {
        let data = Data(
            """
            {
              "limits": [
                {"kind":"session","percent":21},
                {"kind":"weekly_all","percent":44.5}
              ],
              "cedar_ember": {
                "grants": [
                  {
                    "id":"full-one",
                    "label":"Full reset",
                    "resets_left":1,
                    "ends_at":"2026-12-10T22:00:00Z",
                    "clears":["five_hour","seven_day"],
                    "type":"full"
                  },
                  {
                    "id":"fable-two",
                    "label":"Fable reset",
                    "resets_left":2,
                    "ends_at":"2027-03-09T07:59:00Z",
                    "clears":["five_hour","seven_day_overage_included"],
                    "type":"session",
                    "gives_back_weekly":true
                  },
                  {
                    "id":"paused",
                    "label":"Full reset",
                    "resets_left":1,
                    "clears":["seven_day"],
                    "paused":true,
                    "type":"full"
                  },
                  {
                    "id":"session-only",
                    "label":"Session reset",
                    "resets_left":1,
                    "clears":["five_hour"],
                    "type":"session"
                  }
                ]
              }
            }
            """.utf8
        )

        let result = try ClaudeUsageParser.parse(data)

        #expect(result.bankedResets?.count == 3)
        #expect(result.bankedResets?.map(\.kind) == [.full, .fable, .fable])
        #expect(result.bankedResets?.map(\.id) == [
            "full-one-0",
            "fable-two-0",
            "fable-two-1",
        ])
        #expect(result.bankedResets?.allSatisfy { $0.expiresAt != nil } == true)
    }

    @Test
    func preservesAnExplicitlyEmptyResetInventory() throws {
        let data = Data(
            """
            {
              "limits": [
                {"kind":"session","percent":21},
                {"kind":"weekly_all","percent":44.5}
              ],
              "cedar_ember": {"grants":[]}
            }
            """.utf8
        )

        let result = try ClaudeUsageParser.parse(data)

        #expect(result.bankedResets == [])
    }

    @Test
    func extractsOnlyTheMatchingOrganizationCachePayload() {
        let organizationID = "87440e30-a959-4bbf-8d24-0dc4f60f1ac9"
        let endpoint =
            "https://claude.ai/api/organizations/\(organizationID)/usage?cedar_ember=1&skip_spend=1"
        let payload = Data([0x28, 0xb5, 0x2f, 0xfd, 0x01, 0x02])
        let entry = cacheEntry(key: "1/0/\(endpoint)", payload: payload)

        #expect(
            ClaudeDesktopResetCacheReader.compressedPayload(
                from: entry,
                expectedURL: endpoint
            ) == payload
        )
        #expect(
            ClaudeDesktopResetCacheReader.compressedPayload(
                from: entry,
                expectedURL: endpoint.replacingOccurrences(
                    of: organizationID,
                    with: "different-organization"
                )
            ) == nil
        )
    }

    @Test
    func keepsInactiveBucketsVisible() throws {
        let data = Data(
            """
            {
              "limits": [
                {"kind":"session","percent":90,"is_active":false},
                {"kind":"weekly_all","percent":10,"is_active":true}
              ]
            }
            """.utf8
        )

        let result = try ClaudeUsageParser.parse(data)
        #expect(result.session?.remainingPercent == 10)
        #expect(result.weekly?.remainingPercent == 90)
    }

    @Test
    func rejectsResponsesWithoutRequiredBuckets() {
        let data = Data(
            """
            {"limits":[{"kind":"weekly_scoped","percent":20}]}
            """.utf8
        )

        #expect(throws: LimitBarError.self) {
            try ClaudeUsageParser.parse(data)
        }
    }

    private func cacheEntry(key: String, payload: Data) -> Data {
        let keyData = Data(key.utf8)
        var entry = Data(repeating: 0, count: 24)
        let keyLength = UInt32(keyData.count)
        entry[12] = UInt8(keyLength & 0xff)
        entry[13] = UInt8((keyLength >> 8) & 0xff)
        entry[14] = UInt8((keyLength >> 16) & 0xff)
        entry[15] = UInt8((keyLength >> 24) & 0xff)
        entry.append(keyData)
        entry.append(payload)
        return entry
    }

    private var usageCredentialsJSON: String {
        """
        {
          "claudeAiOauth": {
            "accessToken": "access-token",
            "refreshToken": "refresh-token",
            "expiresAt": 4102444800000,
            "scopes": ["user:inference", "user:profile"]
          }
        }
        """
    }
}
