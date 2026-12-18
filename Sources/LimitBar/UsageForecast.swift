import Foundation

struct UsageForecast: Equatable, Sendable {
  enum Outcome: Equatable, Sendable {
    case depletes(at: Date)
    case lastsThroughReset
    case stable
  }

  enum Method: Equatable, Sendable {
    case recentWeighted
    case dailyRhythm
    case weeklyRhythm
  }

  struct ProjectionPoint: Equatable, Sendable {
    let date: Date
    let remainingPercent: Double
    let lowerRemainingPercent: Double
    let upperRemainingPercent: Double
  }

  let outcome: Outcome
  let consumedPercentagePointsPerHour: Double
  let projection: [ProjectionPoint]
  let method: Method

  init(
    outcome: Outcome,
    consumedPercentagePointsPerHour: Double,
    projection: [ProjectionPoint] = [],
    method: Method = .recentWeighted
  ) {
    self.outcome = outcome
    self.consumedPercentagePointsPerHour = consumedPercentagePointsPerHour
    self.projection = projection
    self.method = method
  }
}

struct UsageHistorySeries: Equatable, Sendable {
  struct Point: Equatable, Sendable {
    let date: Date
    let remainingPercent: Double
    let origin: SnapshotOrigin?
    let isCurrent: Bool
  }

  let points: [Point]
  let resetAt: Date?
}

struct UsageChartDomain: Equatable, Sendable {
  let start: Date
  let end: Date

  static func resolve(
    resetAt: Date?,
    forecast: UsageForecast?,
    now: Date
  ) -> UsageChartDomain {
    let forecastEnd = forecast?.projection.last?.date ?? now
    let end = max(now, resetAt ?? now, forecastEnd)
    let start =
      resetAt?.addingTimeInterval(-WeeklyPacing.duration)
      ?? now.addingTimeInterval(-UsageForecaster.lookback)
    return UsageChartDomain(start: start, end: end)
  }
}

enum UsageForecaster {
  struct Point: Equatable, Sendable {
    let date: Date
    let remainingPercent: Double
  }

  private struct Segment {
    let start: Date
    let end: Date
    let consumed: Double

    var hours: Double {
      end.timeIntervalSince(start) / 3_600
    }

    var rate: Double {
      consumed / hours
    }

    var midpoint: Date {
      start.addingTimeInterval(end.timeIntervalSince(start) / 2)
    }
  }

  private struct Profile {
    let hourlyRates: [Int: Double]
    let weekdayModifiers: [Int: Double]
    let globalRate: Double
    let blend: Double
    let method: UsageForecast.Method

    func rate(at date: Date, calendar: Calendar) -> Double {
      let hour = calendar.component(.hour, from: date)
      let weekday = calendar.component(.weekday, from: date)
      let hourly = hourlyRates[hour] ?? globalRate
      return hourly * (weekdayModifiers[weekday] ?? 1)
    }
  }

  static let lookback: TimeInterval = 24 * 60 * 60
  static let profileLookback: TimeInterval = 28 * 24 * 60 * 60
  static let minimumSpan: TimeInterval = 2 * 60 * 60
  static let minimumRate = 0.01
  private static let recentHalfLife: TimeInterval = 12 * 60 * 60
  private static let maximumSegmentGap: TimeInterval = 4 * 60 * 60
  private static let idleSegmentStep: TimeInterval = 60 * 60
  private static let unchangedTolerance = 0.0001
  private static let projectionStep: TimeInterval = 60 * 60
  private static let minimumDailyProfileSpan: TimeInterval = 7 * 24 * 60 * 60
  private static let minimumWeeklyProfileSpan: TimeInterval = 14 * 24 * 60 * 60

  static func forecast(
    points: [Point],
    currentRemainingPercent: Double?,
    resetAt: Date?,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> UsageForecast? {
    guard let currentRemainingPercent else { return nil }

    var allSamples =
      points
      .filter {
        $0.date >= now.addingTimeInterval(-profileLookback)
          && $0.date <= now
      }
      .sorted { $0.date < $1.date }
    allSamples.append(
      Point(date: now, remainingPercent: currentRemainingPercent)
    )
    allSamples = deduplicated(allSamples)

    let weeklyStart = resetAt?.addingTimeInterval(-WeeklyPacing.duration)
    let recentCutoff = maxDate(
      now.addingTimeInterval(-lookback),
      weeklyStart
    )
    let currentWindowSamples = samplesAfterLastReset(
      allSamples.filter { $0.date >= recentCutoff }
    )
    let recentSamples: [Point]
    if hasMinimumCoverage(currentWindowSamples) {
      recentSamples = currentWindowSamples
    } else if let previousWindowSamples = previousWindowSamples(
      from: allSamples,
      now: now
    ), hasMinimumCoverage(previousWindowSamples) {
      // Immediately after a reset, the new window has no measurable pace yet.
      // Seed the projection with the latest completed window until the new
      // window accumulates enough history to replace it.
      recentSamples = previousWindowSamples
    } else {
      return nil
    }

    let recentSegments = segments(from: recentSamples)
    guard !recentSegments.isEmpty else { return nil }
    let recentRate = weightedRecentRate(
      segments: recentSegments,
      now: now
    )
    let rateUncertainty = weightedRateUncertainty(
      segments: recentSegments,
      meanRate: recentRate,
      now: now
    )
    let profile = buildProfile(
      segments: segments(from: allSamples),
      samples: allSamples,
      now: now,
      calendar: calendar
    )

    let method = profile?.method ?? .recentWeighted
    let horizon: Date
    if let resetAt, resetAt > now {
      horizon = resetAt
    } else {
      guard recentRate > minimumRate else {
        return UsageForecast(
          outcome: .stable,
          consumedPercentagePointsPerHour: max(0, recentRate),
          projection: [
            UsageForecast.ProjectionPoint(
              date: now,
              remainingPercent: currentRemainingPercent,
              lowerRemainingPercent: currentRemainingPercent,
              upperRemainingPercent: currentRemainingPercent
            )
          ],
          method: method
        )
      }
      horizon = now.addingTimeInterval(
        currentRemainingPercent / recentRate * 3_600
      )
    }

    var projection = [
      UsageForecast.ProjectionPoint(
        date: now,
        remainingPercent: currentRemainingPercent,
        lowerRemainingPercent: currentRemainingPercent,
        upperRemainingPercent: currentRemainingPercent
      )
    ]
    var cursor = now
    var remaining = currentRemainingPercent
    var depletionAt: Date?
    var totalConsumed = 0.0

    while cursor < horizon, remaining > 0 {
      let next = min(
        horizon,
        cursor.addingTimeInterval(projectionStep)
      )
      let hours = next.timeIntervalSince(cursor) / 3_600
      let midpoint = cursor.addingTimeInterval(
        next.timeIntervalSince(cursor) / 2
      )
      let profiledRate =
        profile?.rate(at: midpoint, calendar: calendar)
        ?? recentRate
      let rate = max(
        0,
        recentRate * (1 - (profile?.blend ?? 0))
          + profiledRate * (profile?.blend ?? 0)
      )
      let consumed = rate * hours
      let nextRemaining = max(0, remaining - consumed)
      let elapsedHours = next.timeIntervalSince(now) / 3_600
      let uncertainty = min(
        35,
        rateUncertainty * sqrt(max(0, elapsedHours))
      )

      if nextRemaining <= 0, consumed > 0 {
        let fraction = remaining / consumed
        let exact = cursor.addingTimeInterval(
          next.timeIntervalSince(cursor) * fraction
        )
        depletionAt = exact
        projection.append(
          UsageForecast.ProjectionPoint(
            date: exact,
            remainingPercent: 0,
            lowerRemainingPercent: 0,
            upperRemainingPercent: min(100, uncertainty)
          )
        )
        totalConsumed += remaining
        remaining = 0
        cursor = exact
        break
      }

      remaining = nextRemaining
      totalConsumed += consumed
      cursor = next
      projection.append(
        UsageForecast.ProjectionPoint(
          date: next,
          remainingPercent: remaining,
          lowerRemainingPercent: max(0, remaining - uncertainty),
          upperRemainingPercent: min(100, remaining + uncertainty)
        )
      )
    }

    let elapsedHours = max(0.001, cursor.timeIntervalSince(now) / 3_600)
    let averageRate = totalConsumed / elapsedHours
    let outcome: UsageForecast.Outcome
    if let depletionAt, resetAt.map({ depletionAt < $0 }) ?? true {
      outcome = .depletes(at: depletionAt)
    } else if averageRate <= minimumRate {
      outcome = .stable
    } else {
      outcome = .lastsThroughReset
    }
    return UsageForecast(
      outcome: outcome,
      consumedPercentagePointsPerHour: averageRate,
      projection: projection,
      method: method
    )
  }

  private static func segments(from points: [Point]) -> [Segment] {
    zip(points, points.dropFirst()).flatMap { first, second -> [Segment] in
      let duration = second.date.timeIntervalSince(first.date)
      guard duration > 0 else { return [] }
      let consumed = first.remainingPercent - second.remainingPercent
      // A rising remaining percentage means a reset or provider correction.
      guard consumed >= 0 else { return [] }
      if duration <= maximumSegmentGap {
        return [
          Segment(
            start: first.date,
            end: second.date,
            consumed: consumed
          )
        ]
      }

      // A long unchanged interval is confirmed idle time. Split it across
      // hours so the recent rate and time-of-day profile both learn the pause.
      // Long intervals with consumption remain excluded because the snapshots
      // cannot tell when that consumption happened.
      guard consumed <= unchangedTolerance else { return [] }
      var result: [Segment] = []
      var cursor = first.date
      while cursor < second.date {
        let end = min(
          second.date,
          cursor.addingTimeInterval(idleSegmentStep)
        )
        result.append(
          Segment(start: cursor, end: end, consumed: 0)
        )
        cursor = end
      }
      return result
    }
  }

  private static func samplesAfterLastReset(_ points: [Point]) -> [Point] {
    guard let latestResetIndex = latestResetIndex(in: points) else {
      return points
    }
    return Array(points[latestResetIndex...])
  }

  private static func previousWindowSamples(
    from points: [Point],
    now: Date
  ) -> [Point]? {
    let candidates = points.filter {
      $0.date >= now.addingTimeInterval(-lookback) && $0.date <= now
    }
    guard
      let latestResetIndex = latestResetIndex(in: candidates),
      latestResetIndex > 0
    else {
      return nil
    }
    let previousWindow = Array(candidates[..<latestResetIndex])
    return samplesAfterLastReset(previousWindow)
  }

  private static func latestResetIndex(in points: [Point]) -> Int? {
    guard points.count > 1 else { return nil }
    var latestResetIndex: Int?
    for index in 1..<points.count {
      let jump =
        points[index].remainingPercent
        - points[index - 1].remainingPercent
      if jump >= AdaptiveSnapshotPolicy.resetJumpChange {
        latestResetIndex = index
      }
    }
    return latestResetIndex
  }

  private static func hasMinimumCoverage(_ points: [Point]) -> Bool {
    guard
      points.count >= 3,
      let first = points.first,
      let last = points.last
    else {
      return false
    }
    return last.date.timeIntervalSince(first.date) >= minimumSpan
  }

  private static func weightedRecentRate(
    segments: [Segment],
    now: Date
  ) -> Double {
    let weighted = segments.reduce(into: (consumed: 0.0, hours: 0.0)) {
      result,
      segment in
      let age = max(0, now.timeIntervalSince(segment.midpoint))
      let decay = pow(0.5, age / recentHalfLife)
      result.consumed += segment.consumed * decay
      result.hours += segment.hours * decay
    }
    guard weighted.hours > 0 else { return 0 }
    return weighted.consumed / weighted.hours
  }

  private static func weightedRateUncertainty(
    segments: [Segment],
    meanRate: Double,
    now: Date
  ) -> Double {
    var weightedVariance = 0.0
    var totalWeight = 0.0
    for segment in segments {
      let age = max(0, now.timeIntervalSince(segment.midpoint))
      let decay = pow(0.5, age / recentHalfLife)
      let weight = segment.hours * decay
      weightedVariance += weight * pow(segment.rate - meanRate, 2)
      totalWeight += weight
    }
    guard totalWeight > 0 else { return 0 }
    let standardDeviation = sqrt(weightedVariance / totalWeight)
    let effectiveSamples = sqrt(Double(min(segments.count, 8)))
    return 1.64 * standardDeviation / max(1, effectiveSamples)
  }

  private static func buildProfile(
    segments: [Segment],
    samples: [Point],
    now: Date,
    calendar: Calendar
  ) -> Profile? {
    guard
      segments.count >= 48,
      let first = samples.first
    else {
      return nil
    }
    let span = now.timeIntervalSince(first.date)
    guard span >= minimumDailyProfileSpan else { return nil }

    var hourly: [Int: (consumed: Double, hours: Double)] = [:]
    var weekdays: [Int: (consumed: Double, hours: Double)] = [:]
    var totalConsumed = 0.0
    var totalHours = 0.0
    for segment in segments {
      let hour = calendar.component(.hour, from: segment.midpoint)
      let weekday = calendar.component(.weekday, from: segment.midpoint)
      hourly[hour, default: (0, 0)].consumed += segment.consumed
      hourly[hour, default: (0, 0)].hours += segment.hours
      weekdays[weekday, default: (0, 0)].consumed += segment.consumed
      weekdays[weekday, default: (0, 0)].hours += segment.hours
      totalConsumed += segment.consumed
      totalHours += segment.hours
    }
    guard totalHours > 0 else { return nil }
    let globalRate = totalConsumed / totalHours
    let hourlyRates = hourly.compactMapValues { value in
      value.hours >= 1 ? value.consumed / value.hours : nil
    }
    guard hourlyRates.count >= 12 else { return nil }

    let spanDays = span / (24 * 60 * 60)
    let blend = min(0.55, 0.25 + max(0, spanDays - 7) * 0.04)
    let hasWeeklyProfile = span >= minimumWeeklyProfileSpan
    let weekdayModifiers: [Int: Double]
    if hasWeeklyProfile, globalRate > minimumRate {
      weekdayModifiers = weekdays.compactMapValues { value in
        guard value.hours >= 4 else { return nil }
        return max(0.5, min(1.5, value.consumed / value.hours / globalRate))
      }
    } else {
      weekdayModifiers = [:]
    }
    return Profile(
      hourlyRates: hourlyRates,
      weekdayModifiers: weekdayModifiers,
      globalRate: globalRate,
      blend: blend,
      method: hasWeeklyProfile ? .weeklyRhythm : .dailyRhythm
    )
  }

  private static func maxDate(_ first: Date, _ second: Date?) -> Date {
    guard let second else { return first }
    return max(first, second)
  }

  private static func deduplicated(_ points: [Point]) -> [Point] {
    var result: [Point] = []
    for point in points {
      if let last = result.last, abs(point.date.timeIntervalSince(last.date)) < 1 {
        result[result.count - 1] = point
      } else {
        result.append(point)
      }
    }
    return result
  }
}
