import Foundation

struct CodexUsageClient: Sendable {
    static let appServerArguments = [
        "-s", "read-only",
        "-a", "never",
        "app-server",
    ]

    func fetch() async throws -> CodexUsageResult {
        try await Task.detached(priority: .utility) {
            let executableURL = try Self.requireExecutableURL()
            try CodexLoginProbe.requireAuthentication(executableURL: executableURL)
            let client = try CodexRPCClient(executableURL: executableURL)
            defer { client.shutdown() }
            try client.initialize()
            let response = try client.rateLimits()
            return try CodexUsageParser.result(from: response)
        }.value
    }

    static func executableURL() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return executableURL(home: home) {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    static func executableURL(
        home: URL,
        isExecutable: (String) -> Bool
    ) -> URL? {
        executableCandidates(home: home).first {
            isExecutable($0.path)
        }
    }

    private static func executableCandidates(home: URL) -> [URL] {
        [
            home.appendingPathComponent(".local/bin/codex"),
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
            URL(fileURLWithPath: "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex"),
            URL(fileURLWithPath: "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex"),
            URL(fileURLWithPath: "/Applications/Codex.app/Contents/Resources/codex"),
        ]
    }

    private static func requireExecutableURL() throws -> URL {
        guard let executableURL = executableURL() else {
            throw LimitBarError.executableNotFound("Codex")
        }
        return executableURL
    }
}

struct CodexUsageResult: Equatable, Sendable {
    let weekly: LimitValue
    let resetCredits: [CodexResetCredit]?
}

enum CodexUsageParser {
    static func parse(_ data: Data) throws -> CodexUsageResult {
        try result(from: JSONDecoder().decode(CodexRateLimitsResponse.self, from: data))
    }

    fileprivate static func result(
        from response: CodexRateLimitsResponse
    ) throws -> CodexUsageResult {
        guard let weekly = response.weeklyWindow else {
            throw LimitBarError.malformedResponse("недельный Codex limit отсутствует")
        }
        return CodexUsageResult(
            weekly: LimitValue(
                usedPercent: weekly.usedPercent,
                resetsAt: weekly.resetsAt.map {
                    Date(timeIntervalSince1970: TimeInterval($0))
                }
            ),
            resetCredits: response.availableResetCredits
        )
    }
}

private enum CodexLoginProbe {
    static func requireAuthentication(executableURL: URL) throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["login", "status"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw LimitBarError.notAuthenticated("Codex")
        }
    }
}

private struct CodexRateLimitsResponse: Decodable {
    let rateLimits: CodexRateLimit
    let rateLimitsByLimitId: [String: CodexRateLimit]?
    let rateLimitResetCredits: CodexResetCreditInventory?

    enum CodingKeys: String, CodingKey {
        case rateLimits
        case rateLimitsByLimitId
        case rateLimitsByLimitIdSnake = "rate_limits_by_limit_id"
        case rateLimitResetCredits
        case rateLimitResetCreditsSnake = "rate_limit_reset_credits"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rateLimits = try container.decode(CodexRateLimit.self, forKey: .rateLimits)
        rateLimitsByLimitId =
            (try? container.decodeIfPresent([String: CodexRateLimit].self, forKey: .rateLimitsByLimitId))
            ?? (try? container.decodeIfPresent([String: CodexRateLimit].self, forKey: .rateLimitsByLimitIdSnake))
        rateLimitResetCredits =
            (try? container.decodeIfPresent(CodexResetCreditInventory.self, forKey: .rateLimitResetCredits))
            ?? (try? container.decodeIfPresent(CodexResetCreditInventory.self, forKey: .rateLimitResetCreditsSnake))
    }

    var weeklyWindow: CodexWindow? {
        let canonical = rateLimitsByLimitId?["codex"] ?? rateLimits
        let candidates = [canonical.primary, canonical.secondary].compactMap { $0 }
        return candidates.first { ($0.windowDurationMins ?? 0) >= 7 * 24 * 60 }
            ?? candidates.max { ($0.windowDurationMins ?? 0) < ($1.windowDurationMins ?? 0) }
    }

    var availableResetCredits: [CodexResetCredit]? {
        rateLimitResetCredits?.credits
            .filter { $0.status.caseInsensitiveCompare("available") == .orderedSame }
            .sorted { $0.expiresAt < $1.expiresAt }
    }
}

private struct CodexResetCreditInventory: Decodable {
    let credits: [CodexResetCredit]
}

private struct CodexRateLimit: Decodable {
    let primary: CodexWindow?
    let secondary: CodexWindow?
}

private struct CodexWindow: Decodable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: Int?
}

private final class CodexRPCClient: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let reader = JSONLineReader()
    private var nextID = 1

    init(executableURL: URL) throws {
        process.executableURL = executableURL
        process.arguments = CodexUsageClient.appServerArguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        output.fileHandleForReading.readabilityHandler = { [reader] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                reader.close()
            } else {
                reader.append(data)
            }
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty {
                handle.readabilityHandler = nil
            }
        }
        try process.run()
    }

    func initialize() throws {
        _ = try request(
            method: "initialize",
            params: ["clientInfo": ["name": "LimitBar", "version": "0.1.0"]],
            timeout: 8
        )
        try send(["method": "initialized", "params": [:]])
    }

    func rateLimits() throws -> CodexRateLimitsResponse {
        let message = try request(method: "account/rateLimits/read", timeout: 8)
        guard let result = message["result"] else {
            throw LimitBarError.malformedResponse("Codex result отсутствует")
        }
        let data = try JSONSerialization.data(withJSONObject: result)
        return try JSONDecoder().decode(CodexRateLimitsResponse.self, from: data)
    }

    func shutdown() {
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
        }
    }

    private func request(
        method: String,
        params: [String: Any] = [:],
        timeout: TimeInterval
    ) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        try send(["id": id, "method": method, "params": params])

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let message = reader.next(until: deadline) else {
                if !process.isRunning {
                    throw LimitBarError.rpcClosed
                }
                throw LimitBarError.rpcTimeout(method)
            }
            if message["id"] == nil {
                continue
            }
            let responseID = (message["id"] as? NSNumber)?.intValue ?? message["id"] as? Int
            guard responseID == id else { continue }
            if let error = message["error"] as? [String: Any] {
                let message = error["message"] as? String ?? method
                if let statusCode = CodexRPCErrorParser.httpStatus(from: message) {
                    throw LimitBarError.http(statusCode, retryAfter: nil)
                }
                throw LimitBarError.malformedResponse(message)
            }
            return message
        }
        throw LimitBarError.rpcTimeout(method)
    }

    private func send(_ payload: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

}

enum CodexRPCErrorParser {
    static func httpStatus(from message: String) -> Int? {
        for marker in [" failed: ", " HTTP ", " status "] {
            guard let markerRange = message.range(of: marker) else { continue }
            let suffix = message[markerRange.upperBound...]
            let digits = suffix.prefix { $0.isNumber }
            guard let statusCode = Int(digits), (100...599).contains(statusCode) else {
                continue
            }
            return statusCode
        }
        return nil
    }
}

private final class JSONLineReader: @unchecked Sendable {
    private let condition = NSCondition()
    private var buffer = Data()
    private var messages: [[String: Any]] = []
    private var isClosed = false

    func append(_ data: Data) {
        condition.lock()
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] {
                messages.append(object)
            }
        }
        condition.broadcast()
        condition.unlock()
    }

    func close() {
        condition.lock()
        isClosed = true
        condition.broadcast()
        condition.unlock()
    }

    func next(until deadline: Date) -> [String: Any]? {
        condition.lock()
        defer { condition.unlock() }
        while messages.isEmpty && !isClosed {
            guard condition.wait(until: deadline) else { return nil }
        }
        return messages.isEmpty ? nil : messages.removeFirst()
    }
}
