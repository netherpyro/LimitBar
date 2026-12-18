import Foundation

struct SnapshotStore: Sendable {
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
                .appendingPathComponent("snapshots.json")
        }
    }

    func load(
        retention: SnapshotRetention = .sixMonths,
        now: Date = Date()
    ) -> [UsageSnapshot] {
        guard let data = try? Data(contentsOf: fileURL),
              let values = try? JSONDecoder().decode([UsageSnapshot].self, from: data)
        else {
            return []
        }
        return retained(values, retention: retention, now: now)
    }

    func append(
        _ snapshot: UsageSnapshot,
        retention: SnapshotRetention = .sixMonths
    ) throws -> [UsageSnapshot] {
        guard snapshot.hasValues else {
            return load(retention: retention, now: snapshot.capturedAt)
        }
        var values = load(retention: retention, now: snapshot.capturedAt)
        values.insert(snapshot, at: 0)

        try write(values)
        return values
    }

    func prune(
        retention: SnapshotRetention,
        now: Date = Date()
    ) throws -> [UsageSnapshot] {
        let values = load(retention: retention, now: now)
        try write(values)
        return values
    }

    func replace(_ snapshots: [UsageSnapshot]) throws {
        try write(snapshots)
    }

    private func retained(
        _ values: [UsageSnapshot],
        retention: SnapshotRetention,
        now: Date
    ) -> [UsageSnapshot] {
        let filtered: [UsageSnapshot]
        if let days = retention.days {
            let cutoff = Calendar.current.date(
                byAdding: .day,
                value: -days,
                to: now
            ) ?? .distantPast
            filtered = values.filter { $0.capturedAt >= cutoff }
        } else {
            filtered = values
        }
        return filtered.sorted { $0.capturedAt > $1.capturedAt }
    }

    private func write(_ values: [UsageSnapshot]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder.pretty.encode(values)
        try data.write(to: fileURL, options: .atomic)
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
