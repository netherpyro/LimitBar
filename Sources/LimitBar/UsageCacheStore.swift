import Foundation

struct UsageCache: Codable, Equatable, Sendable {
    var codexWeekly: LimitValue?
    var codexResetCredits: [CodexResetCredit]?
    var claudeSession: LimitValue?
    var claudeWeekly: LimitValue?
    var claudeFable: LimitValue?
    var claudeBankedResets: [ClaudeBankedReset]?
    var claudeAltSession: LimitValue?
    var claudeAltWeekly: LimitValue?
    var claudeAltFable: LimitValue?
    var claudeAltBankedResets: [ClaudeBankedReset]?
    var cursorModels: LimitValue?
    var cursorOtherModels: LimitValue?
    var codexUpdatedAt: Date?
    var claudeUpdatedAt: Date?
    var claudeAltUpdatedAt: Date?
    var cursorUpdatedAt: Date?

    var hasValues: Bool {
        codexWeekly != nil
            || codexResetCredits?.isEmpty == false
            || claudeSession != nil
            || claudeWeekly != nil
            || claudeFable != nil
            || claudeBankedResets?.isEmpty == false
            || claudeAltSession != nil
            || claudeAltWeekly != nil
            || claudeAltFable != nil
            || claudeAltBankedResets?.isEmpty == false
            || cursorModels != nil
            || cursorOtherModels != nil
    }

    init(
        codexWeekly: LimitValue? = nil,
        codexResetCredits: [CodexResetCredit]? = nil,
        claudeSession: LimitValue? = nil,
        claudeWeekly: LimitValue? = nil,
        claudeFable: LimitValue? = nil,
        claudeBankedResets: [ClaudeBankedReset]? = nil,
        claudeAltSession: LimitValue? = nil,
        claudeAltWeekly: LimitValue? = nil,
        claudeAltFable: LimitValue? = nil,
        claudeAltBankedResets: [ClaudeBankedReset]? = nil,
        cursorModels: LimitValue? = nil,
        cursorOtherModels: LimitValue? = nil,
        codexUpdatedAt: Date? = nil,
        claudeUpdatedAt: Date? = nil,
        claudeAltUpdatedAt: Date? = nil,
        cursorUpdatedAt: Date? = nil
    ) {
        self.codexWeekly = codexWeekly
        self.codexResetCredits = codexResetCredits
        self.claudeSession = claudeSession
        self.claudeWeekly = claudeWeekly
        self.claudeFable = claudeFable
        self.claudeBankedResets = claudeBankedResets
        self.claudeAltSession = claudeAltSession
        self.claudeAltWeekly = claudeAltWeekly
        self.claudeAltFable = claudeAltFable
        self.claudeAltBankedResets = claudeAltBankedResets
        self.cursorModels = cursorModels
        self.cursorOtherModels = cursorOtherModels
        self.codexUpdatedAt = codexUpdatedAt
        self.claudeUpdatedAt = claudeUpdatedAt
        self.claudeAltUpdatedAt = claudeAltUpdatedAt
        self.cursorUpdatedAt = cursorUpdatedAt
    }

    init(snapshot: UsageSnapshot) {
        codexWeekly = snapshot.codexWeeklyRemaining.map {
            LimitValue(usedPercent: 100 - $0, resetsAt: nil)
        }
        codexResetCredits = nil
        let session = snapshot.claudeSessionRemaining.map {
            LimitValue(usedPercent: 100 - $0, resetsAt: nil)
        }
        let weekly = snapshot.claudeWeeklyRemaining.map {
            LimitValue(usedPercent: 100 - $0, resetsAt: nil)
        }
        let fable = snapshot.claudeFableRemaining.map {
            LimitValue(usedPercent: 100 - $0, resetsAt: nil)
        }
        if snapshot.effectiveClaudeAccount == .main {
            claudeSession = session
            claudeWeekly = weekly
            claudeFable = fable
            claudeBankedResets = nil
            claudeAltSession = nil
            claudeAltWeekly = nil
            claudeAltFable = nil
            claudeAltBankedResets = nil
        } else {
            claudeSession = nil
            claudeWeekly = nil
            claudeFable = nil
            claudeBankedResets = nil
            claudeAltSession = session
            claudeAltWeekly = weekly
            claudeAltFable = fable
            claudeAltBankedResets = nil
        }
        cursorModels = nil
        cursorOtherModels = nil
        codexUpdatedAt = snapshot.codexWeeklyRemaining == nil ? nil : snapshot.capturedAt
        let claudeCapturedAt =
            snapshot.claudeSessionRemaining == nil
                && snapshot.claudeWeeklyRemaining == nil
                && snapshot.claudeFableRemaining == nil
            ? nil
            : snapshot.capturedAt
        claudeUpdatedAt = snapshot.effectiveClaudeAccount == .main
            ? claudeCapturedAt
            : nil
        claudeAltUpdatedAt = snapshot.effectiveClaudeAccount == .alt
            ? claudeCapturedAt
            : nil
        cursorUpdatedAt = nil
    }
}

struct UsageCacheStore: Sendable {
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first!
            self.fileURL = support
                .appendingPathComponent("LimitBar", isDirectory: true)
                .appendingPathComponent("usage-cache.json")
        }
    }

    func load() -> UsageCache? {
        guard
            let data = try? Data(contentsOf: fileURL),
            let cache = try? JSONDecoder().decode(UsageCache.self, from: data),
            cache.hasValues
        else {
            return nil
        }
        return cache
    }

    func save(_ cache: UsageCache) throws {
        guard cache.hasValues else { return }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder.pretty.encode(cache)
        try data.write(to: fileURL, options: .atomic)
    }
}
