import Foundation
import Testing
@testable import LimitBar

@Suite("Live subscription probes")
struct LiveUsageTests {
    @Test
    func startsCodexAppServerWithSupportedApprovalPolicy() {
        #expect(CodexUsageClient.appServerArguments == [
            "-s", "read-only",
            "-a", "never",
            "app-server",
        ])
    }

    @Test
    func resolvesCurrentBundledCodexLauncherBeforeLegacyPath() {
        let current =
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        let legacy = "/Applications/ChatGPT.app/Contents/Resources/codex"
        let executablePaths = Set([current, legacy])

        let resolved = CodexUsageClient.executableURL(
            home: URL(fileURLWithPath: "/Users/test")
        ) { executablePaths.contains($0) }

        #expect(resolved?.path == current)
    }

    @Test
    func readsCodexAndClaudeWithoutModelCalls() async throws {
        guard ProcessInfo.processInfo.environment["LIMITBAR_LIVE_TEST"] == "1" else {
            return
        }

        async let codex = CodexUsageClient().fetch()
        let claudeProfile = ClaudeAccountProfile.available.first ?? .main
        async let claude = ClaudeUsageClient(profile: claudeProfile).fetch()
        let (codexValue, claudeValue) = try await (codex, claude)

        #expect((0...100).contains(codexValue.weekly.usedPercent))
        #expect(claudeValue.session != nil)
        #expect(claudeValue.weekly != nil)
        #expect(claudeValue.fable != nil)
    }

    @Test
    func readsCodexWithoutModelCalls() async throws {
        guard ProcessInfo.processInfo.environment["LIMITBAR_LIVE_TEST"] == "1" else {
            return
        }

        let codex = try await CodexUsageClient().fetch()

        #expect((0...100).contains(codex.weekly.usedPercent))
        #expect(codex.resetCredits != nil)
        #expect(codex.resetCredits?.allSatisfy { $0.status == "available" } == true)
    }

    @Test
    func readsCursorWithoutModelCalls() async throws {
        guard ProcessInfo.processInfo.environment["LIMITBAR_CURSOR_LIVE_TEST"] == "1" else {
            return
        }

        let cursor = try await CursorUsageClient().fetch(
            allowKeychainInteraction: false
        )

        #expect((0...100).contains(cursor.cursorModels.usedPercent))
        #expect((0...100).contains(cursor.otherModels.usedPercent))
    }
}
