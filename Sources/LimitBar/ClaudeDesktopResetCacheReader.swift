import Foundation

enum ClaudeDesktopResetCacheReader {
  private static let simpleCacheHeaderSize = 24
  private static let maximumEntrySize = 2 * 1_024 * 1_024
  private static let endpointSuffix = "/usage?cedar_ember=1&skip_spend=1"

  static func read(for profile: ClaudeAccountProfile) -> [ClaudeBankedReset]? {
    guard
      let organizationID = organizationID(for: profile),
      let zstdURL = zstdExecutableURL()
    else {
      return nil
    }

    let cacheDirectory = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Claude/Cache/Cache_Data")
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: cacheDirectory,
        includingPropertiesForKeys: [
          .contentModificationDateKey,
          .fileSizeKey,
          .isRegularFileKey,
        ],
        options: [.skipsHiddenFiles]
      )
    else {
      return nil
    }

    let expectedURL =
      "https://claude.ai/api/organizations/\(organizationID)\(endpointSuffix)"
    let candidates = entries.compactMap { url -> (URL, Date)? in
      guard
        let values = try? url.resourceValues(
          forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        ),
        values.isRegularFile == true,
        let size = values.fileSize,
        size <= maximumEntrySize
      else {
        return nil
      }
      return (url, values.contentModificationDate ?? .distantPast)
    }
    .sorted { $0.1 > $1.1 }

    for (url, _) in candidates {
      guard
        let entry = try? Data(contentsOf: url, options: .mappedIfSafe),
        let compressedPayload = compressedPayload(
          from: entry,
          expectedURL: expectedURL
        ),
        let payload = decompress(compressedPayload, with: zstdURL),
        let resets = try? ClaudeUsageParser.parse(payload).bankedResets
      else {
        continue
      }
      return resets.filter { reset in
        reset.expiresAt.map { $0 > Date() } ?? true
      }
    }
    return nil
  }

  static func compressedPayload(
    from entry: Data,
    expectedURL: String
  ) -> Data? {
    guard entry.count >= simpleCacheHeaderSize else { return nil }
    let keyLength = entry[12..<16].enumerated().reduce(0) { result, byte in
      result | (Int(byte.element) << (byte.offset * 8))
    }
    let keyStart = simpleCacheHeaderSize
    let payloadStart = keyStart + keyLength
    guard
      keyLength > 0,
      payloadStart < entry.count,
      let key = String(data: entry[keyStart..<payloadStart], encoding: .utf8),
      key.hasSuffix(expectedURL)
    else {
      return nil
    }
    return entry[payloadStart...]
  }

  private static func organizationID(
    for profile: ClaudeAccountProfile
  ) -> String? {
    struct ClaudeConfig: Decodable {
      struct OAuthAccount: Decodable {
        let organizationUuid: String?
      }
      let oauthAccount: OAuthAccount?
    }

    let configURL = profile.configDirectory.appendingPathComponent(".claude.json")
    guard
      let data = try? Data(contentsOf: configURL),
      let config = try? JSONDecoder().decode(ClaudeConfig.self, from: data)
    else {
      return nil
    }
    return config.oauthAccount?.organizationUuid
  }

  private static func zstdExecutableURL() -> URL? {
    [
      URL(fileURLWithPath: "/opt/homebrew/bin/zstd"),
      URL(fileURLWithPath: "/usr/local/bin/zstd"),
      URL(fileURLWithPath: "/usr/bin/zstd"),
    ]
    .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }

  private static func decompress(
    _ data: Data,
    with executableURL: URL
  ) -> Data? {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = executableURL
    process.arguments = ["-d", "-q", "-c"]
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
      input.fileHandleForWriting.write(data)
      try input.fileHandleForWriting.close()
      let decoded = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      // Chromium Simple Cache can append its own footer after the zstd frame.
      // zstd decodes the complete frame, then reports the trailing bytes as an
      // error. The JSON parser remains the authority for the decoded payload.
      return decoded.isEmpty ? nil : decoded
    } catch {
      process.terminate()
      return nil
    }
  }
}
