import Foundation
import LocalAuthentication
import Security

struct CursorUsageClient: Sendable {
  private let endpoint = URL(
    string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage"
  )!
  private let credentials = CursorCredentialReader()

  func fetch(
    allowKeychainInteraction: Bool = false
  ) async throws -> CursorUsageResult {
    let token = try await credentials.accessToken(
      allowInteraction: allowKeychainInteraction
    )
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = 15
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
    request.setValue("true", forHTTPHeaderField: "x-ghost-mode")
    request.setValue(Self.clientVersion(), forHTTPHeaderField: "x-cursor-client-version")
    request.httpBody = Data("{}".utf8)

    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw LimitBarError.malformedResponse("Cursor HTTP response")
    }
    guard (200..<300).contains(http.statusCode) else {
      if http.statusCode == 401 || http.statusCode == 403 {
        await credentials.invalidate()
        throw LimitBarError.notAuthenticated("Cursor")
      }
      throw LimitBarError.http(
        http.statusCode,
        retryAfter: RetryAfterParser.delay(
          from: http.value(forHTTPHeaderField: "Retry-After")
        )
      )
    }
    return try CursorUsageParser.parse(data)
  }

  static func executableURL() -> URL? {
    let candidates = [
      FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/bin/cursor-agent"),
      URL(fileURLWithPath: "/opt/homebrew/bin/cursor-agent"),
      URL(fileURLWithPath: "/usr/local/bin/cursor-agent"),
    ]
    return candidates.first {
      FileManager.default.isExecutableFile(atPath: $0.path)
    }
  }

  private static func clientVersion() -> String {
    guard let executable = executableURL() else {
      return "extension-unknown"
    }
    let resolved = executable.resolvingSymlinksInPath()
    let version = resolved
      .deletingLastPathComponent()
      .lastPathComponent
    return version.isEmpty ? "extension-unknown" : "extension-\(version)"
  }
}

struct CursorUsageResult: Equatable, Sendable {
  let cursorModels: LimitValue
  let otherModels: LimitValue
}

enum CursorUsageParser {
  static func parse(_ data: Data) throws -> CursorUsageResult {
    do {
      let response = try JSONDecoder().decode(CursorUsageResponse.self, from: data)
      guard response.enabled else {
        throw LimitBarError.malformedResponse("Cursor usage is disabled")
      }
      let resetAt = try date(fromMilliseconds: response.billingCycleEnd)
      return CursorUsageResult(
        cursorModels: limit(
          usedPercent: response.planUsage.autoPercentUsed,
          resetAt: resetAt
        ),
        otherModels: limit(
          usedPercent: response.planUsage.apiPercentUsed,
          resetAt: resetAt
        )
      )
    } catch let error as LimitBarError {
      throw error
    } catch {
      throw LimitBarError.malformedResponse("Cursor current-period usage")
    }
  }

  private static func limit(
    usedPercent: Double,
    resetAt: Date
  ) -> LimitValue {
    LimitValue(
      usedPercent: min(100, max(0, usedPercent)),
      resetsAt: resetAt
    )
  }

  private static func date(fromMilliseconds value: String) throws -> Date {
    guard let milliseconds = Double(value), milliseconds > 0 else {
      throw LimitBarError.malformedResponse("Cursor billing-cycle end")
    }
    return Date(timeIntervalSince1970: milliseconds / 1_000)
  }
}

private struct CursorUsageResponse: Decodable {
  struct PlanUsage: Decodable {
    let autoPercentUsed: Double
    let apiPercentUsed: Double
  }

  let billingCycleEnd: String
  let planUsage: PlanUsage
  let enabled: Bool
}

private actor CursorCredentialReader {
  private struct Read {
    let id = UUID()
  }

  private static let readTimeout: Duration = .seconds(10)
  private var cachedToken: String?
  private var inFlight: Read?
  private var waiters: [UUID: CheckedContinuation<String, Error>] = [:]

  func accessToken(allowInteraction: Bool) async throws -> String {
    if let cachedToken {
      return cachedToken
    }
    let waiterID = UUID()
    return try await withCheckedThrowingContinuation { continuation in
      waiters[waiterID] = continuation
      if inFlight == nil {
        startRead(allowInteraction: allowInteraction)
      }
      Task { [weak self] in
        try? await Task.sleep(for: Self.readTimeout)
        await self?.expireWaiter(waiterID)
      }
    }
  }

  func invalidate() {
    cachedToken = nil
  }

  private func startRead(allowInteraction: Bool) {
    let read = Read()
    inFlight = read
    Task.detached(priority: .userInitiated) { [weak self] in
      let result = Result {
        try Self.loadToken(allowInteraction: allowInteraction)
      }
      await self?.completeRead(read.id, with: result)
    }
  }

  private func completeRead(
    _ id: UUID,
    with result: Result<String, Error>
  ) {
    guard inFlight?.id == id else { return }
    inFlight = nil
    if case .success(let token) = result {
      cachedToken = token
    }
    let continuations = waiters.values
    waiters.removeAll()
    for continuation in continuations {
      continuation.resume(with: result)
    }
  }

  private func expireWaiter(_ id: UUID) {
    guard let continuation = waiters.removeValue(forKey: id) else { return }
    continuation.resume(
      throwing: LimitBarError.credentialTimeout("Cursor")
    )
  }

  private nonisolated static func loadToken(
    allowInteraction: Bool
  ) throws -> String {
    let context = LAContext()
    context.localizedReason = "LimitBar needs access to Cursor credentials"
    context.interactionNotAllowed = !allowInteraction
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccount as String: "cursor-user",
      kSecAttrService as String: "cursor-access-token",
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
      kSecUseAuthenticationContext as String: context,
    ]
    var item: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else {
      switch status {
      case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
        throw LimitBarError.credentialsLocked("Cursor")
      case errSecItemNotFound:
        throw LimitBarError.notAuthenticated("Cursor")
      default:
        throw LimitBarError.localClientFailure(
          "Cursor Keychain (OSStatus \(status))"
        )
      }
    }
    let token = String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !token.isEmpty else {
      throw LimitBarError.notAuthenticated("Cursor")
    }
    return token
  }
}
