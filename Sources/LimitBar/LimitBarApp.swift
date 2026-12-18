import AppKit
import SwiftUI

private enum BrandColor {
  // Sampled from published provider brand palettes.
  static let codex = Color(red: 95 / 255, green: 116 / 255, blue: 248 / 255)
  static let claude = Color(red: 226 / 255, green: 127 / 255, blue: 87 / 255)
  static let cursor = Color(red: 141 / 255, green: 235 / 255, blue: 236 / 255)
  static let bankedReset = Color(
    red: 192 / 255,
    green: 112 / 255,
    blue: 255 / 255
  )
  static let codexNS = NSColor(
    srgbRed: 95 / 255,
    green: 116 / 255,
    blue: 248 / 255,
    alpha: 1
  )
  static let claudeNS = NSColor(
    srgbRed: 226 / 255,
    green: 127 / 255,
    blue: 87 / 255,
    alpha: 1
  )

  static func codexStatusNS(for colorScheme: ColorScheme) -> NSColor {
    colorScheme == .light
      ? NSColor(srgbRed: 45 / 255, green: 59 / 255, blue: 190 / 255, alpha: 1)
      : codexNS
  }

  static func claudeStatusNS(for colorScheme: ColorScheme) -> NSColor {
    colorScheme == .light
      ? NSColor(srgbRed: 154 / 255, green: 61 / 255, blue: 28 / 255, alpha: 1)
      : claudeNS
  }
}

private enum ProviderStatusAppearance {
  private static let degradedRed = 242 / 255.0
  private static let degradedGreen = 194 / 255.0
  private static let degradedBlue = 75 / 255.0
  private static let outageRed = 229 / 255.0
  private static let outageGreen = 127 / 255.0
  private static let outageBlue = 100 / 255.0

  static func color(_ state: OfficialServiceState) -> Color {
    switch state {
    case .operational: .green
    case .degraded:
      Color(
        red: degradedRed,
        green: degradedGreen,
        blue: degradedBlue
      )
    case .outage:
      Color(
        red: outageRed,
        green: outageGreen,
        blue: outageBlue
      )
    }
  }

  static func nsIncidentColor(_ state: OfficialServiceState?) -> NSColor? {
    switch state {
    case .degraded:
      NSColor(
        srgbRed: degradedRed,
        green: degradedGreen,
        blue: degradedBlue,
        alpha: 1
      )
    case .outage:
      NSColor(
        srgbRed: outageRed,
        green: outageGreen,
        blue: outageBlue,
        alpha: 1
      )
    case .operational, .none: nil
    }
  }

  static func systemImage(_ state: OfficialServiceState) -> String {
    switch state {
    case .operational: "checkmark.circle"
    case .degraded: "exclamationmark.circle.fill"
    case .outage: "xmark.octagon.fill"
    }
  }
}

enum IncidentUnderlineGeometry {
  private static let horizontalInset: CGFloat = 4
  private static let halfWaveWidth: CGFloat = 2
  private static let lowY: CGFloat = 0.9
  private static let highY: CGFloat = 2.3

  static func points(at x: CGFloat, width: CGFloat) -> [NSPoint] {
    let startX = x + horizontalInset
    let endX = x + width - horizontalInset
    guard endX > startX else { return [] }

    var result = [NSPoint(x: startX, y: lowY)]
    var pointX = startX + halfWaveWidth
    var isHigh = true
    while pointX < endX {
      result.append(NSPoint(x: pointX, y: isHigh ? highY : lowY))
      pointX += halfWaveWidth
      isHigh.toggle()
    }
    result.append(NSPoint(x: endX, y: isHigh ? highY : lowY))
    return result
  }
}

private enum LimitLabel {
  static func weekly(_ language: AppLanguage) -> String {
    language.text("Weekly", "Недельный")
  }

  static func session(_ language: AppLanguage) -> String {
    language.text("5h", "5ч")
  }
}

@main
struct LimitBarApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @StateObject private var viewModel = UsageViewModel()

  var body: some Scene {
    MenuBarExtra {
      UsagePopover(viewModel: viewModel)
    } label: {
      MenuBarMeters(
        usage: viewModel.usage,
        claudeAccount: viewModel.selectedClaudeAccount,
        codexDisplayMode: viewModel.codexDisplayMode,
        claudeDisplayMode: viewModel.claudeDisplayMode,
        automaticPollingEnabled: viewModel.automaticPollingEnabled,
        codexOfficialServiceState: viewModel.codexOfficialServiceState,
        claudeOfficialServiceState: viewModel.claudeOfficialServiceState,
        language: viewModel.language
      )
    }
    .menuBarExtraStyle(.window)
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    AutoLaunchManager.enable()
  }
}

private struct MenuBarMeters: View {
  @Environment(\.colorScheme) private var colorScheme
  let usage: CurrentUsage
  let claudeAccount: ClaudeAccountProfile
  let codexDisplayMode: LimitDisplayMode
  let claudeDisplayMode: LimitDisplayMode
  let automaticPollingEnabled: Bool
  let codexOfficialServiceState: OfficialServiceState?
  let claudeOfficialServiceState: OfficialServiceState?
  let language: AppLanguage

  var body: some View {
    Image(nsImage: statusImage())
      .renderingMode(.original)
      .accessibilityLabel(accessibilityText)
  }

  private var accessibilityText: String {
    let codex = accessibleValue(
      usage.codexWeekly,
      hasIssue: usage.codexIssue != nil,
      mode: codexDisplayMode
    )
    let claude = accessibleValue(
      usage.claudeWeekly,
      hasIssue: usage.claudeIssue != nil,
      mode: claudeDisplayMode
    )
    let codexStatus = incidentAccessibility(codexOfficialServiceState)
    let claudeStatus = incidentAccessibility(claudeOfficialServiceState)
    return "Codex \(codex)\(codexStatus), \(claudeAccount.credentialName) \(claude)\(claudeStatus)"
  }

  private func incidentAccessibility(_ state: OfficialServiceState?) -> String {
    guard let state, let title = state.incidentTitle(language: language) else {
      return ""
    }
    return ", \(title)"
  }

  private func accessibleValue(
    _ value: LimitValue?,
    hasIssue: Bool,
    mode: LimitDisplayMode
  ) -> String {
    if hasIssue {
      return language.text("error", "ошибка")
    }
    guard let value else {
      return language.text("no data", "нет данных")
    }
    let percent = Int(displayPercent(value, mode: mode).rounded())
    return mode == .remaining
      ? language.text("\(percent)% remaining", "осталось \(percent)%")
      : language.text("\(percent)% used", "использовано \(percent)%")
  }

  private func menuValue(
    _ value: LimitValue?,
    hasIssue: Bool,
    mode: LimitDisplayMode
  ) -> (String, Bool) {
    if hasIssue {
      return ("!", true)
    }
    guard let value else {
      return ("—%", false)
    }
    return ("\(Int(displayPercent(value, mode: mode).rounded()))%", false)
  }

  private func statusImage() -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    let codex = menuValue(
      usage.codexWeekly,
      hasIssue: usage.codexIssue != nil,
      mode: codexDisplayMode
    )
    let claude = menuValue(
      usage.claudeWeekly,
      hasIssue: usage.claudeIssue != nil,
      mode: claudeDisplayMode
    )
    let pausedColor = NSColor.secondaryLabelColor
    let codexColor =
      automaticPollingEnabled
        && usage.codexIssue == nil
        && usage.codexWeekly != nil
      ? BrandColor.codexStatusNS(for: colorScheme)
      : pausedColor
    let claudeColor =
      automaticPollingEnabled
        && usage.claudeIssue == nil
        && usage.claudeWeekly != nil
      ? BrandColor.claudeStatusNS(for: colorScheme)
      : pausedColor
    let codexTextColor =
      codex.1 && automaticPollingEnabled
      ? NSColor.systemRed
      : codexColor
    let claudeTextColor =
      claude.1 && automaticPollingEnabled
      ? NSColor.systemRed
      : claudeColor
    let circleSlotWidth: CGFloat = 11
    let segmentHorizontalPadding: CGFloat = 4
    let segmentGap: CGFloat = 4
    let codexWidth = (codex.0 as NSString).size(
      withAttributes: [.font: font]
    ).width
    let claudeWidth = (claude.0 as NSString).size(
      withAttributes: [.font: font]
    ).width
    let codexSegmentWidth =
      segmentHorizontalPadding * 2 + circleSlotWidth + codexWidth
    let claudeSegmentWidth =
      segmentHorizontalPadding * 2 + circleSlotWidth + claudeWidth
    let image = NSImage(
      size: NSSize(
        width: ceil(codexSegmentWidth + segmentGap + claudeSegmentWidth),
        height: 18
      )
    )
    image.lockFocus()
    var x: CGFloat = 0
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.88)
    shadow.shadowBlurRadius = 5.4
    shadow.shadowOffset = .zero

    drawProviderIncidentUnderline(
      at: x,
      width: codexSegmentWidth,
      officialState: codexOfficialServiceState
    )
    drawProviderCircle(
      at: x + segmentHorizontalPadding,
      slotWidth: circleSlotWidth,
      fillColor: codexColor,
      shadow: shadow
    )
    x += segmentHorizontalPadding + circleSlotWidth
    drawStatusText(
      codex.0,
      at: x,
      font: font,
      color: codexTextColor,
      shadow: shadow
    )
    x = codexSegmentWidth + segmentGap
    drawProviderIncidentUnderline(
      at: x,
      width: claudeSegmentWidth,
      officialState: claudeOfficialServiceState
    )
    drawProviderCircle(
      at: x + segmentHorizontalPadding,
      slotWidth: circleSlotWidth,
      fillColor: claudeColor,
      shadow: shadow
    )
    x += segmentHorizontalPadding + circleSlotWidth
    drawStatusText(
      claude.0,
      at: x,
      font: font,
      color: claudeTextColor,
      shadow: shadow
    )
    image.unlockFocus()
    image.isTemplate = false
    return image
  }

  private func drawProviderIncidentUnderline(
    at x: CGFloat,
    width: CGFloat,
    officialState: OfficialServiceState?
  ) {
    guard
      automaticPollingEnabled,
      let incidentColor = ProviderStatusAppearance.nsIncidentColor(officialState)
    else {
      return
    }
    let points = IncidentUnderlineGeometry.points(at: x, width: width)
    guard let first = points.first else { return }

    let path = NSBezierPath()
    path.move(to: first)
    for point in points.dropFirst() {
      path.line(to: point)
    }
    NSGraphicsContext.current?.saveGraphicsState()
    incidentColor.setStroke()
    path.lineWidth = 1.25
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
    NSGraphicsContext.current?.restoreGraphicsState()
  }

  private func drawProviderCircle(
    at x: CGFloat,
    slotWidth: CGFloat,
    fillColor: NSColor,
    shadow: NSShadow
  ) {
    let center = NSPoint(x: x + slotWidth / 2, y: 9)
    let fillDiameter: CGFloat = 7.5
    let circleRect = NSRect(
      x: center.x - fillDiameter / 2,
      y: center.y - fillDiameter / 2,
      width: fillDiameter,
      height: fillDiameter
    )
    NSGraphicsContext.current?.saveGraphicsState()
    shadow.set()
    fillColor.setFill()
    NSBezierPath(ovalIn: circleRect).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
  }

  private func drawStatusText(
    _ text: String,
    at x: CGFloat,
    font: NSFont,
    color: NSColor,
    shadow: NSShadow
  ) {
    (text as NSString).draw(
      at: NSPoint(x: x, y: 1.5),
      withAttributes: [
        .font: font,
        .foregroundColor: color,
        .shadow: shadow,
      ]
    )
  }
}

private struct ProviderGradientIndicator: View {
  let isRefreshing: Bool
  let automaticPollingEnabled: Bool

  var body: some View {
    ZStack(alignment: .leading) {
      LinearGradient(
        gradient: baseGradient,
        startPoint: .leading,
        endPoint: .trailing
      )
      TimelineView(
        .animation(
          minimumInterval: 1.0 / 30.0,
          paused: !isRefreshing
        )
      ) { context in
        GeometryReader { geometry in
          let duration = 1.35
          let phase =
            context.date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: duration) / duration
          let sheenWidth = max(48, geometry.size.width * 0.18)
          let start = geometry.size.width * 0.08
          let end = geometry.size.width * 0.92 - sheenWidth

          LinearGradient(
            colors: [
              Color.white.opacity(0),
              Color.white.opacity(0.72),
              Color.white.opacity(0),
            ],
            startPoint: .leading,
            endPoint: .trailing
          )
          .frame(width: sheenWidth)
          .offset(x: start + max(0, end - start) * phase)
        }
      }
      .opacity(isRefreshing ? 1 : 0)
      .animation(
        .easeOut(duration: isRefreshing ? 0.18 : 0.45),
        value: isRefreshing
      )
    }
    .frame(height: 2)
    .clipped()
    .accessibilityHidden(true)
  }

  private var baseGradient: Gradient {
    if automaticPollingEnabled {
      return Gradient(stops: [
        .init(color: BrandColor.codex.opacity(0), location: 0),
        .init(color: BrandColor.codex, location: 0.08),
        .init(color: BrandColor.codex, location: 0.38),
        .init(color: BrandColor.claude, location: 0.62),
        .init(color: BrandColor.claude, location: 0.92),
        .init(color: BrandColor.claude.opacity(0), location: 1),
      ])
    }
    let paused = Color.secondary.opacity(0.62)
    return Gradient(stops: [
      .init(color: paused.opacity(0), location: 0),
      .init(color: paused, location: 0.08),
      .init(color: paused, location: 0.92),
      .init(color: paused.opacity(0), location: 1),
    ])
  }
}

private struct BankedResetDot: Identifiable {
  let id: String
  let help: String
}

private struct UsagePopover: View {
  @ObservedObject var viewModel: UsageViewModel
  @State private var isSnapshotHistoryPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      header
      ProviderGradientIndicator(
        isRefreshing: viewModel.isRefreshing,
        automaticPollingEnabled: viewModel.automaticPollingEnabled
      )
      .padding(.horizontal, -16)

      Group {
        SectionTitle(
          "Codex",
          color: viewModel.automaticPollingEnabled
            ? BrandColor.codex
            : .secondary,
          officialState: viewModel.automaticPollingEnabled
            ? viewModel.codexOfficialServiceState
            : nil,
          language: viewModel.language
        )
        LimitRow(
          title: LimitLabel.weekly(viewModel.language),
          value: viewModel.usage.codexWeekly,
          color: BrandColor.codex,
          displayMode: viewModel.codexDisplayMode,
          language: viewModel.language,
          isStale: viewModel.usage.codexIssue != nil
            || !viewModel.automaticPollingEnabled,
          weeklyTickCount: viewModel.weeklyTickCount,
          pacingEnabled: viewModel.weeklyGhostEnabled,
          bankedResetDots: viewModel.bankedResetsVisible
            ? codexBankedResetDots
            : []
        )
        if let issue = viewModel.usage.codexIssue {
          ErrorRow(
            issue: issue,
            lastSuccessAt: viewModel.codexLastSuccessAt,
            language: viewModel.language,
            actionTitle: codexRecoveryTitle(for: issue),
            actionDisabled: viewModel.isCodexLoginRunning
          ) {
            switch issue.kind {
            case .authentication:
              viewModel.signInToCodex()
            case .localClient:
              Task {
                await viewModel.refreshCodexOnly()
              }
            default:
              break
            }
          }
        }
        if viewModel.snapshotsEnabled {
          ProviderBurnDownCard(
            provider: .codex,
            color: BrandColor.codex,
            viewModel: viewModel
          )
        }
      }

      Divider()

      Group {
        HStack {
          SectionTitle(
            "Claude",
            color: viewModel.automaticPollingEnabled
              ? BrandColor.claude
              : .secondary,
            officialState: viewModel.automaticPollingEnabled
              ? viewModel.claudeOfficialServiceState
              : nil,
            language: viewModel.language
          )
          Spacer()
          if viewModel.availableClaudeAccounts.count > 1 {
            Picker(
              viewModel.language.text("Claude account", "Аккаунт Claude"),
              selection: Binding(
                get: { viewModel.selectedClaudeAccount },
                set: { viewModel.selectClaudeAccount($0) }
              )
            ) {
              ForEach(viewModel.availableClaudeAccounts) { account in
                Text(account.pickerTitle(language: viewModel.language))
                  .tag(account)
              }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 150)
            .disabled(
              viewModel.isRefreshing
            )
          }
        }
        LimitRow(
          title: LimitLabel.session(viewModel.language),
          value: viewModel.usage.claudeSession,
          color: BrandColor.claude,
          displayMode: viewModel.claudeDisplayMode,
          language: viewModel.language,
          isStale: viewModel.usage.claudeIssue != nil
            || !viewModel.automaticPollingEnabled,
          noResetNeededWhenFull: true
        )
        LimitRow(
          title: LimitLabel.weekly(viewModel.language),
          value: viewModel.usage.claudeWeekly,
          color: BrandColor.claude,
          displayMode: viewModel.claudeDisplayMode,
          language: viewModel.language,
          isStale: viewModel.usage.claudeIssue != nil
            || !viewModel.automaticPollingEnabled,
          weeklyTickCount: viewModel.weeklyTickCount,
          pacingEnabled: viewModel.weeklyGhostEnabled,
          bankedResetDots: viewModel.bankedResetsVisible
            ? claudeBankedResetDots(kind: .full)
            : []
        )
        LimitRow(
          title: "Fable",
          value: viewModel.usage.claudeFable,
          color: BrandColor.claude,
          displayMode: viewModel.claudeDisplayMode,
          language: viewModel.language,
          isStale: viewModel.usage.claudeIssue != nil
            || !viewModel.automaticPollingEnabled,
          weeklyTickCount: viewModel.weeklyTickCount,
          pacingEnabled: viewModel.weeklyGhostEnabled,
          bankedResetDots: viewModel.bankedResetsVisible
            ? claudeBankedResetDots(kind: .fable)
            : []
        )
        if let issue = viewModel.usage.claudeIssue {
          ErrorRow(
            issue: issue,
            lastSuccessAt: viewModel.claudeLastSuccessAt,
            language: viewModel.language,
            actionTitle: nil,
            actionDisabled: false
          ) {}
        }
        if viewModel.snapshotsEnabled {
          ProviderBurnDownCard(
            provider: .claude,
            color: BrandColor.claude,
            viewModel: viewModel
          )
        }
      }

      if ProviderConfiguration.cursorEnabled {
        Divider()

        Group {
          SectionTitle(
            "Cursor",
            color: viewModel.automaticPollingEnabled
              ? BrandColor.cursor
              : .secondary
          )
          LimitRow(
            title: viewModel.language.text("Frontier Models", "Frontier модели"),
            value: viewModel.usage.cursorOtherModels,
            color: BrandColor.cursor,
            displayMode: viewModel.cursorDisplayMode,
            language: viewModel.language,
            isStale: viewModel.usage.cursorIssue != nil
              || !viewModel.automaticPollingEnabled,
            fractionDigits: 1
          )
          LimitRow(
            title: viewModel.language.text("Cursor Models", "Модели Cursor"),
            value: viewModel.usage.cursorModels,
            color: BrandColor.cursor,
            displayMode: viewModel.cursorDisplayMode,
            language: viewModel.language,
            isStale: viewModel.usage.cursorIssue != nil
              || !viewModel.automaticPollingEnabled,
            fractionDigits: 1
          )
          if let issue = viewModel.usage.cursorIssue {
            ErrorRow(
              issue: issue,
              lastSuccessAt: viewModel.cursorLastSuccessAt,
              language: viewModel.language,
              actionTitle: cursorRecoveryTitle(for: issue),
              actionDisabled:
                viewModel.isCursorLoginRunning || viewModel.isCursorRefreshing
            ) {
              switch issue.kind {
              case .credentialAccess:
                Task {
                  await viewModel.refreshCursorOnly(
                    allowKeychainInteraction: true
                  )
                }
              case .authentication:
                viewModel.signInToCursor()
              case .localClient:
                Task {
                  await viewModel.refreshCursorOnly()
                }
              default:
                break
              }
            }
          }
        }
      }

      if viewModel.snapshotsEnabled {
        Divider()
        snapshots
      }
    }
    .padding(16)
    .frame(width: 430)
  }

  private var codexBankedResetDots: [BankedResetDot] {
    viewModel.usage.codexResetCredits.map { credit in
      BankedResetDot(
        id: "codex-\(credit.id)",
        help: bankedResetHelp(
          title: credit.title,
          expiresAt: credit.expiresAt
        )
      )
    }
  }

  private func claudeBankedResetDots(
    kind: ClaudeBankedResetKind
  ) -> [BankedResetDot] {
    viewModel.usage.claudeBankedResets
      .filter { $0.kind == kind }
      .map { reset in
        BankedResetDot(
          id: "claude-\(reset.id)",
          help: bankedResetHelp(
            title: kind == .full ? "Full reset" : "Fable reset",
            expiresAt: reset.expiresAt
          )
        )
      }
  }

  private func bankedResetHelp(
    title: String,
    expiresAt: Date?
  ) -> String {
    guard let expiresAt else {
      return viewModel.language.text(
        "\(title) · expiration unavailable",
        "\(title) · дата истечения недоступна"
      )
    }
    let date = DateText.bankedResetExpiry(
      expiresAt,
      language: viewModel.language
    )
    return viewModel.language.text(
      "\(title) · expires \(date)",
      "\(title) · истекает \(date)"
    )
  }

  private func codexRecoveryTitle(for issue: ProviderIssue) -> String? {
    switch issue.kind {
    case .authentication:
      viewModel.isCodexLoginRunning
        ? viewModel.language.text("Signing in…", "Вход…")
        : viewModel.language.text(
          "Sign in to Codex",
          "Войти в Codex"
        )
    case .localClient:
      viewModel.language.text(
        "Retry Codex CLI",
        "Повторить Codex CLI"
      )
    default:
      nil
    }
  }

  private func cursorRecoveryTitle(for issue: ProviderIssue) -> String? {
    switch issue.kind {
    case .credentialAccess:
      viewModel.language.text(
        "Unlock Cursor",
        "Разблокировать Cursor"
      )
    case .authentication:
      viewModel.isCursorLoginRunning
        ? viewModel.language.text("Signing in…", "Вход…")
        : viewModel.language.text(
          "Sign in to Cursor",
          "Войти в Cursor"
        )
    case .localClient:
      viewModel.language.text(
        "Retry Cursor CLI",
        "Повторить Cursor CLI"
      )
    default:
      nil
    }
  }

  private var automaticPollingEnabledBinding: Binding<Bool> {
    Binding(
      get: { viewModel.automaticPollingEnabled },
      set: { viewModel.automaticPollingEnabled = $0 }
    )
  }

  private var header: some View {
    HStack {
      Toggle("", isOn: automaticPollingEnabledBinding)
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .help(
          viewModel.language.text(
            "Automatic polling",
            "Автоматический опрос"
          )
        )
      if let refreshedAt = viewModel.usage.refreshedAt {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Text(
            Self.refreshStatus(
              refreshedAt: refreshedAt,
              nextRefreshAt: viewModel.nextRefreshAt,
              automaticPollingEnabled: viewModel.automaticPollingEnabled,
              now: context.date,
              language: viewModel.language
            )
          )
          .font(.callout)
          .foregroundStyle(.secondary)
        }
      } else {
        Text(viewModel.language.text("Waiting for data", "Ожидание данных"))
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Spacer()
      SettingsButton(viewModel: viewModel)
      TimelineView(.periodic(from: .now, by: 1)) { context in
        Button {
          Task {
            await viewModel.refreshManually()
          }
        } label: {
          if viewModel.isRefreshing {
            ProgressView()
              .controlSize(.small)
          } else {
            Image(systemName: "arrow.clockwise")
          }
        }
        .buttonStyle(.borderless)
        .disabled(!viewModel.canRefreshManually(at: context.date))
        .help(viewModel.language.text("Refresh", "Обновить"))
      }
    }
  }

  private var snapshots: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        SnapshotHistoryButton(
          snapshots: viewModel.snapshots(
            for: viewModel.selectedClaudeAccount
          ),
          claudeAccount: viewModel.selectedClaudeAccount,
          language: viewModel.language,
          codexDisplayMode: viewModel.codexDisplayMode,
          claudeDisplayMode: viewModel.claudeDisplayMode,
          sessionGap: viewModel.snapshotSessionGap,
          isPresented: $isSnapshotHistoryPresented,
          onClear: viewModel.clearSnapshots
        )
        Spacer()
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Button {
            Task {
              if await viewModel.takeManualSnapshotNow() {
                isSnapshotHistoryPresented = true
              }
            }
          } label: {
            Label(
              viewModel.language.text("Take now", "Снять сейчас"),
              systemImage: "camera"
            )
            .font(.body)
          }
          .buttonStyle(.borderless)
          .disabled(
            !viewModel.canTakeManualSnapshot(at: context.date)
          )
        }
      }
      if let notice = viewModel.snapshotNotice {
        Text(notice)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
  }

  private static func refreshStatus(
    refreshedAt: Date,
    nextRefreshAt: Date?,
    automaticPollingEnabled: Bool,
    now: Date,
    language: AppLanguage
  ) -> String {
    let age = max(0, now.timeIntervalSince(refreshedAt))
    let received =
      age < 5
      ? language.text("Just now", "Только что")
      : DurationText.past(age, language: language)

    guard automaticPollingEnabled else {
      return language.text(
        "\(received) · polling paused",
        "\(received) · опрос остановлен"
      )
    }
    guard let nextRefreshAt else { return received }
    let untilNext = max(0, nextRefreshAt.timeIntervalSince(now))
    return language.text(
      "\(received) · poll \(DurationText.future(untilNext, language: language))",
      "\(received) · опрос \(DurationText.future(untilNext, language: language))"
    )
  }
}

private struct SettingsButton: View {
  @ObservedObject var viewModel: UsageViewModel
  @State private var isPresented = false

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      Image(systemName: "gearshape")
    }
    .buttonStyle(.borderless)
    .help(viewModel.language.text("Settings", "Настройки"))
    .popover(isPresented: $isPresented, arrowEdge: .top) {
      SettingsPopover(viewModel: viewModel)
    }
  }
}

private struct SettingsPopover: View {
  @ObservedObject var viewModel: UsageViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionTitle(viewModel.language.text("Settings", "Настройки"))

      Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
        GridRow {
          Text(viewModel.language.text("Notifications", "Уведомления"))
          NotificationSettingsControl(viewModel: viewModel)
        }

        GridRow {
          Text(viewModel.language.text("Language", "Язык"))
          Picker(
            "",
            selection: Binding(
              get: { viewModel.language },
              set: { viewModel.language = $0 }
            )
          ) {
            ForEach(AppLanguage.allCases) { language in
              Text(language.title).tag(language)
            }
          }
          .labelsHidden()
        }

        GridRow {
          Text(viewModel.language.text("Codex display", "Отображение Codex"))
          displayModePicker(selection: codexDisplayModeBinding)
        }

        GridRow {
          Text(viewModel.language.text("Claude display", "Отображение Claude"))
          displayModePicker(selection: claudeDisplayModeBinding)
        }

        GridRow {
          Text(viewModel.language.text("Banked resets", "Сохранённые сбросы"))
          Toggle("", isOn: bankedResetsVisibleBinding)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }

        if ProviderConfiguration.cursorEnabled {
          GridRow {
            Text(viewModel.language.text("Cursor display", "Отображение Cursor"))
            displayModePicker(selection: cursorDisplayModeBinding)
          }
        }

        Divider()
          .gridCellColumns(2)

        GridRow {
          Text(viewModel.language.text("Snapshots", "Снимки"))
          Toggle("", isOn: snapshotsEnabledBinding)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }

        GridRow {
          Text(viewModel.language.text("Interval", "Интервал"))
          Picker("", selection: snapshotIntervalBinding) {
            ForEach(SnapshotInterval.allCases) { interval in
              Text(interval.title(language: viewModel.language)).tag(interval)
            }
          }
          .labelsHidden()
          .disabled(
            !viewModel.snapshotsEnabled || !viewModel.automaticPollingEnabled
          )
        }

        GridRow {
          Text(viewModel.language.text("Keep", "Хранить"))
          Picker("", selection: snapshotRetentionBinding) {
            ForEach(SnapshotRetention.allCases) { retention in
              Text(retention.title(language: viewModel.language))
                .tag(retention)
            }
          }
          .labelsHidden()
          .disabled(!viewModel.snapshotsEnabled)
        }

        GridRow {
          Text(viewModel.language.text("Session gap", "Разрыв сессии"))
          Picker("", selection: snapshotSessionGapBinding) {
            ForEach(SnapshotSessionGap.allCases) { gap in
              Text(gap.title(language: viewModel.language))
                .tag(gap)
            }
          }
          .labelsHidden()
          .disabled(!viewModel.snapshotsEnabled)
        }

        Divider()
          .gridCellColumns(2)

        GridRow {
          Text(viewModel.language.text("Weekly pacing", "Недельный темп"))
          Toggle("", isOn: pacingEnabledBinding)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }

        GridRow {
          Text(viewModel.language.text("Workdays", "Рабочих дней"))
          Picker("", selection: weeklyWorkdayCountBinding) {
            ForEach(1...7, id: \.self) { count in
              Text("\(count)").tag(count)
            }
          }
          .labelsHidden()
          .disabled(!viewModel.weeklyGhostEnabled)
        }
      }

      Divider()

      HStack {
        Text("LimitBar \(appVersion) (\(appBuild))")
          .font(.callout)
          .foregroundStyle(.secondary)
        Spacer()
        Button(viewModel.language.text("Quit LimitBar", "Выйти из LimitBar")) {
          NSApp.terminate(nil)
        }
      }
    }
    .padding(14)
    .frame(width: 340)
  }

  private var appVersion: String {
    Bundle.main.object(
      forInfoDictionaryKey: "CFBundleShortVersionString"
    ) as? String ?? "—"
  }

  private var appBuild: String {
    Bundle.main.object(
      forInfoDictionaryKey: "CFBundleVersion"
    ) as? String ?? "—"
  }

  private var codexDisplayModeBinding: Binding<LimitDisplayMode> {
    Binding(
      get: { viewModel.codexDisplayMode },
      set: { viewModel.codexDisplayMode = $0 }
    )
  }

  private var claudeDisplayModeBinding: Binding<LimitDisplayMode> {
    Binding(
      get: { viewModel.claudeDisplayMode },
      set: { viewModel.claudeDisplayMode = $0 }
    )
  }

  private var cursorDisplayModeBinding: Binding<LimitDisplayMode> {
    Binding(
      get: { viewModel.cursorDisplayMode },
      set: { viewModel.cursorDisplayMode = $0 }
    )
  }

  private var snapshotsEnabledBinding: Binding<Bool> {
    Binding(
      get: { viewModel.snapshotsEnabled },
      set: { viewModel.snapshotsEnabled = $0 }
    )
  }

  private var bankedResetsVisibleBinding: Binding<Bool> {
    Binding(
      get: { viewModel.bankedResetsVisible },
      set: { viewModel.bankedResetsVisible = $0 }
    )
  }

  private var snapshotIntervalBinding: Binding<SnapshotInterval> {
    Binding(
      get: { viewModel.snapshotInterval },
      set: { viewModel.snapshotInterval = $0 }
    )
  }

  private var snapshotRetentionBinding: Binding<SnapshotRetention> {
    Binding(
      get: { viewModel.snapshotRetention },
      set: { viewModel.snapshotRetention = $0 }
    )
  }

  private var snapshotSessionGapBinding: Binding<SnapshotSessionGap> {
    Binding(
      get: { viewModel.snapshotSessionGap },
      set: { viewModel.snapshotSessionGap = $0 }
    )
  }

  private var pacingEnabledBinding: Binding<Bool> {
    Binding(
      get: { viewModel.weeklyGhostEnabled },
      set: { viewModel.weeklyGhostEnabled = $0 }
    )
  }

  private var weeklyWorkdayCountBinding: Binding<Int> {
    Binding(
      get: { viewModel.weeklyWorkdayCount },
      set: { viewModel.weeklyWorkdayCount = $0 }
    )
  }

  private func displayModePicker(
    selection: Binding<LimitDisplayMode>
  ) -> some View {
    Picker("", selection: selection) {
      ForEach(LimitDisplayMode.allCases) { mode in
        Text(mode.title(language: viewModel.language)).tag(mode)
      }
    }
    .labelsHidden()
  }
}

private struct NotificationSettingsControl: View {
  @ObservedObject var viewModel: UsageViewModel

  var body: some View {
    Button {
      Task {
        await viewModel.testNotifications()
      }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: systemImage)
          .foregroundStyle(statusColor)
        Text(buttonTitle)
      }
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .help(helpText)
  }

  private var systemImage: String {
    switch viewModel.notificationAccess {
    case .unknown: "bell.badge"
    case .enabled: "bell.fill"
    case .denied: "bell.slash.fill"
    }
  }

  private var statusColor: Color {
    switch viewModel.notificationAccess {
    case .unknown: .yellow
    case .enabled: .green
    case .denied: .red
    }
  }

  private var buttonTitle: String {
    switch viewModel.notificationAccess {
    case .unknown:
      viewModel.language.text("Enable & test", "Включить и проверить")
    case .enabled:
      viewModel.language.text("Send test", "Отправить тест")
    case .denied:
      viewModel.language.text("Open Settings", "Открыть настройки")
    }
  }

  private var helpText: String {
    switch viewModel.notificationAccess {
    case .unknown:
      viewModel.language.text(
        "Enable and test notifications",
        "Включить и проверить уведомления"
      )
    case .enabled:
      viewModel.language.text(
        "Notifications enabled",
        "Уведомления включены"
      )
    case .denied:
      viewModel.language.text(
        "Notifications denied",
        "Уведомления запрещены"
      )
    }
  }
}

private struct SectionTitle: View {
  let text: String
  let color: Color?
  let officialState: OfficialServiceState?
  let language: AppLanguage

  init(
    _ text: String,
    color: Color? = nil,
    officialState: OfficialServiceState? = nil,
    language: AppLanguage = .english
  ) {
    self.text = text
    self.color = color
    self.officialState = officialState
    self.language = language
  }

  var body: some View {
    HStack(spacing: 6) {
      if let color {
        Circle()
          .fill(color)
          .frame(width: 8, height: 8)
      }
      Text(text)
        .font(.body.weight(.semibold))
      if let officialState,
        let incidentTitle = officialState.incidentTitle(language: language)
      {
        Label(
          incidentTitle,
          systemImage: ProviderStatusAppearance.systemImage(officialState)
        )
        .font(.caption.weight(.semibold))
        .foregroundStyle(ProviderStatusAppearance.color(officialState))
      }
    }
  }
}

private struct LimitRow: View {
  let title: String
  let value: LimitValue?
  let color: Color
  let displayMode: LimitDisplayMode
  let language: AppLanguage
  let isStale: Bool
  var noResetNeededWhenFull = false
  var weeklyTickCount: Int?
  var pacingEnabled = false
  var bankedResetDots: [BankedResetDot] = []
  var fractionDigits = 0

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      content(now: context.date)
    }
  }

  private func content(now: Date) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        HStack(spacing: 7) {
          Text(title)
            .font(.body)
          BankedResetDots(
            dots: bankedResetDots,
            isStale: isStale
          )
        }
        Spacer()
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          if let boundaryDistance = boundaryDistance(now: now) {
            Text(boundaryDistance)
              .font(.callout.monospacedDigit())
              .foregroundStyle(.secondary)
          }
          Text(percentage)
            .font(.body.monospacedDigit().weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      }
      .zIndex(10)

      if let weeklyTickCount {
        WeeklyThresholdBar(
          remainingPercent: value?.remainingPercent,
          resetAt: value?.resetsAt,
          color: color,
          displayMode: displayMode,
          tickCount: weeklyTickCount,
          pacingEnabled: pacingEnabled,
          isStale: isStale,
          language: language,
          now: now
        )
      } else {
        BasicLimitBar(
          displayedPercent: displayedValue,
          color: value == nil || isStale ? .secondary : color
        )
      }

      HStack(spacing: 8) {
        Text(detail)
          .lineLimit(1)
        Spacer(minLength: 4)
        if let pacingDetail = pacingDetail(now: now) {
          Text(pacingDetail)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
      }
      .font(.callout)
      .foregroundStyle(.secondary)
    }
  }

  private var displayedValue: Double {
    value.map { displayPercent($0, mode: displayMode) } ?? 0
  }

  private var percentage: String {
    guard value != nil else { return "—" }
    let percent = displayedValue.formatted(
      .number
        .locale(language == .english ? Locale(identifier: "en_US") : Locale(identifier: "ru_RU"))
        .precision(.fractionLength(fractionDigits))
    )
    return displayMode == .remaining
      ? language.text("\(percent)% remaining", "\(percent)% осталось")
      : language.text("\(percent)% used", "\(percent)% использовано")
  }

  private func boundaryDistance(now: Date) -> String? {
    guard
      weeklyTickCount != nil,
      pacingEnabled,
      !isStale,
      let remainingPercent = value?.remainingPercent,
      WeeklyPacing.comparison(
        actualRemainingPercent: remainingPercent,
        resetAt: value?.resetsAt,
        boundaryCount: weeklyTickCount ?? 0,
        now: now
      )?.isOverspent != false,
      let distance = WeeklyLimitThresholds.distanceToNextBoundary(
        from: remainingPercent,
        boundaryCount: weeklyTickCount ?? 0
      )
    else {
      return nil
    }
    let points = max(1, Int(distance.rounded()))
    return language.text(
      "\(points) pp to boundary",
      "\(points) п.п. до границы"
    )
  }

  private var detail: String {
    guard let reset = value?.resetsAt else {
      if noResetNeededWhenFull,
        let remainingPercent = value?.remainingPercent,
        remainingPercent >= 99.5
      {
        return language.text(
          "No reset needed",
          "Сброс не требуется"
        )
      }
      return language.text("No reset data", "Нет данных о сбросе")
    }
    let absolute = DateText.resetTime(reset, language: language)
    return language.text(
      "Resets \(ResetText.relative(to: reset, language: language)), at \(absolute)",
      "Сброс \(ResetText.relative(to: reset, language: language)), в \(absolute)"
    )
  }

  private func pacingDetail(now: Date) -> String? {
    guard
      weeklyTickCount != nil,
      pacingEnabled,
      let remainingPercent = value?.remainingPercent,
      let corridor = WeeklyPacing.corridor(
        actualRemainingPercent: remainingPercent,
        resetAt: value?.resetsAt,
        boundaryCount: weeklyTickCount ?? 0,
        now: now
      )
    else {
      return nil
    }

    return PacingCorridorText.detail(
      corridor: corridor,
      displayMode: displayMode,
      language: language
    )
  }
}

private struct BankedResetDots: View {
  let dots: [BankedResetDot]
  let isStale: Bool

  var body: some View {
    HStack(spacing: 1) {
      ForEach(dots) { dot in
        BankedResetDotView(dot: dot, isStale: isStale)
      }
    }
    .fixedSize()
    .zIndex(100)
  }
}

private struct BankedResetDotView: View {
  let dot: BankedResetDot
  let isStale: Bool
  @State private var isHovering = false

  var body: some View {
    Circle()
      .fill(BrandColor.bankedReset)
      .frame(width: 4.5, height: 4.5)
      .shadow(
        color: isStale
          ? .clear
          : BrandColor.bankedReset.opacity(0.8),
        radius: isStale ? 0 : 2.5
      )
      .opacity(isStale ? 0.58 : 1)
      .frame(width: 10, height: 10)
      .contentShape(Rectangle())
      .onHover { isHovering = $0 }
      .overlay(alignment: .topLeading) {
        if isHovering {
          Text(dot.help)
            .font(.caption)
            .foregroundStyle(.primary)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6)
                .stroke(Color.primary.opacity(0.14), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
            .offset(x: -8, y: 13)
            .allowsHitTesting(false)
            .transition(.opacity)
            .zIndex(1_000)
        }
      }
      .accessibilityLabel(dot.help)
      .zIndex(isHovering ? 1_000 : 0)
  }
}

private struct BasicLimitBar: View {
  let displayedPercent: Double
  let color: Color

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.primary.opacity(0.13))
        if displayedPercent > 0 {
          Capsule()
            .fill(color)
            .frame(
              width: geometry.size.width
                * CGFloat(max(0, min(100, displayedPercent)) / 100)
            )
        }
      }
      .clipShape(Capsule())
    }
    .frame(height: 8)
  }
}

private struct WeeklyThresholdBar: View {
  let remainingPercent: Double?
  let resetAt: Date?
  let color: Color
  let displayMode: LimitDisplayMode
  let tickCount: Int
  let pacingEnabled: Bool
  let isStale: Bool
  let language: AppLanguage
  let now: Date

  var body: some View {
    GeometryReader { geometry in
      let actual = displayedPercent
      let ideal = idealDisplayedPercent
      let hatchStart = min(actual, ideal ?? actual)
      let hatchWidth =
        comparison?.isOverspent == true
        ? abs((ideal ?? actual) - actual)
        : 0

      ZStack(alignment: .leading) {
        ZStack(alignment: .leading) {
          Capsule()
            .fill(Color.primary.opacity(0.13))
            .frame(height: 8)

          if actual > 0 {
            Capsule()
              .fill(remainingPercent == nil || isStale ? Color.secondary : color)
              .frame(
                width: geometry.size.width * CGFloat(actual / 100),
                height: 8
              )
          }

          if hatchWidth > 0 {
            OverspendHatch()
              .frame(
                width: geometry.size.width * CGFloat(hatchWidth / 100),
                height: 8
              )
              .shadow(
                color: OverspendHatch.glowColor.opacity(0.55),
                radius: 2
              )
              .offset(x: geometry.size.width * CGFloat(hatchStart / 100))
          }
        }
        .frame(height: 8)
        .clipShape(Capsule())

        ForEach(displayTicks, id: \.self) { tick in
          if tick <= actual {
            Circle()
              .fill(PacingColor.passedBoundary.opacity(0.85))
              .frame(width: 3, height: 3)
              .position(
                x: geometry.size.width * CGFloat(tick / 100),
                y: 4
              )
          } else {
            Circle()
              .fill(Color.primary.opacity(0.75))
              .frame(width: 3, height: 3)
              .position(
                x: geometry.size.width * CGFloat(tick / 100),
                y: 4
              )
          }
        }

        if let realTimeIdeal = realTimeIdealDisplayedPercent {
          Rectangle()
            .fill(PacingColor.activeBoundary)
            .frame(width: 1, height: 8)
            .shadow(
              color: realTimeMarkerMissed
                ? .clear
                : PacingColor.activeBoundary.opacity(0.8),
              radius: realTimeMarkerMissed ? 0 : 2.5
            )
            .position(
              x: max(
                0.5,
                min(
                  geometry.size.width - 0.5,
                  geometry.size.width * CGFloat(realTimeIdeal / 100)
                )
              ),
              y: 4
            )
        }

        if let ideal {
          Circle()
            .fill(PacingColor.activeBoundary)
            .frame(width: 5, height: 5)
            .shadow(
              color: allowanceBoundaryMissed
                ? .clear
                : PacingColor.activeBoundary.opacity(0.8),
              radius: allowanceBoundaryMissed ? 0 : 2.5
            )
            .position(
              x: max(
                2.5,
                min(
                  geometry.size.width - 2.5,
                  geometry.size.width * CGFloat(ideal / 100)
                )
              ),
              y: 4
            )
        }

      }
    }
    .frame(height: 8)
    .accessibilityLabel(accessibilityText)
    .help(helpText)
  }

  private var displayedPercent: Double {
    guard let remainingPercent else { return 0 }
    return displayMode == .remaining
      ? max(0, min(100, remainingPercent))
      : max(0, min(100, 100 - remainingPercent))
  }

  private var comparison: WeeklyPacing.Comparison? {
    guard pacingEnabled, let remainingPercent else { return nil }
    return WeeklyPacing.comparison(
      actualRemainingPercent: remainingPercent,
      resetAt: resetAt,
      boundaryCount: tickCount,
      now: now
    )
  }

  private var idealDisplayedPercent: Double? {
    guard let idealRemaining = comparison?.allowanceFloorRemainingPercent else {
      return nil
    }
    return displayMode == .remaining ? idealRemaining : 100 - idealRemaining
  }

  private var realTimeIdealDisplayedPercent: Double? {
    guard
      pacingEnabled,
      let idealRemaining = WeeklyPacing.idealRemainingPercent(
        resetAt: resetAt,
        now: now
      )
    else {
      return nil
    }
    return displayMode == .remaining ? idealRemaining : 100 - idealRemaining
  }

  private var allowanceBoundaryMissed: Bool {
    WeeklyPacing.hasMissedTarget(
      actualRemainingPercent: remainingPercent,
      targetRemainingPercent: comparison?.allowanceFloorRemainingPercent
    )
  }

  private var realTimeMarkerMissed: Bool {
    WeeklyPacing.hasMissedTarget(
      actualRemainingPercent: remainingPercent,
      targetRemainingPercent: WeeklyPacing.idealRemainingPercent(
        resetAt: resetAt,
        now: now
      )
    )
  }

  private var displayTicks: [Double] {
    WeeklyBarTicks.remainingPercents(count: pacingEnabled ? tickCount : 0).map {
      displayMode == .remaining ? $0 : 100 - $0
    }
  }

  private var accessibilityText: String {
    guard
      let remainingPercent,
      let corridor = WeeklyPacing.corridor(
        actualRemainingPercent: remainingPercent,
        resetAt: resetAt,
        boundaryCount: tickCount,
        now: now
      )
    else {
      return language.text("Weekly limit", "Недельный лимит")
    }
    let detail = PacingCorridorText.detail(
      corridor: corridor,
      displayMode: displayMode,
      language: language
    )
    return language.text(
      "Weekly limit. \(detail)",
      "Недельный лимит. \(detail)"
    )
  }

  private var helpText: String {
    guard pacingEnabled else {
      return language.text(
        "Weekly pacing is disabled",
        "Недельный темп отключён"
      )
    }
    guard
      let remainingPercent,
      let corridor = WeeklyPacing.corridor(
        actualRemainingPercent: remainingPercent,
        resetAt: resetAt,
        boundaryCount: tickCount,
        now: now
      )
    else {
      return language.text(
        "No data for weekly pacing",
        "Нет данных для недельного темпа"
      )
    }
    return PacingCorridorText.detail(
      corridor: corridor,
      displayMode: displayMode,
      language: language
    )
  }
}

enum PacingCorridorText {
  static func detail(
    corridor: WeeklyPacing.Corridor,
    displayMode: LimitDisplayMode,
    language: AppLanguage
  ) -> String {
    let displayedFloor =
      displayMode == .remaining
      ? corridor.allowanceFloorRemainingPercent
      : 100 - corridor.allowanceFloorRemainingPercent
    let displayedIdeal =
      displayMode == .remaining
      ? corridor.realTimeIdealRemainingPercent
      : 100 - corridor.realTimeIdealRemainingPercent
    let lower = Int(min(displayedFloor, displayedIdeal).rounded())
    let upper = Int(max(displayedFloor, displayedIdeal).rounded())
    let target = Int(displayedIdeal.rounded())

    switch corridor.position {
    case .below(let deltaPercentagePoints):
      let delta = Int(deltaPercentagePoints.rounded())
      return displayMode == .remaining
        ? language.text(
          "Corridor \(lower)–\(upper)% · \(delta) pp below",
          "Коридор \(lower)–\(upper)% · ниже на \(delta) п.п."
        )
        : language.text(
          "Corridor \(lower)–\(upper)% · \(delta) pp over",
          "Коридор \(lower)–\(upper)% · выше на \(delta) п.п."
        )
    case .within:
      return language.text(
        "Within \(lower)–\(upper)% corridor",
        "В коридоре \(lower)–\(upper)%"
      )
    case .ahead(let deltaPercentagePoints):
      let delta = Int(deltaPercentagePoints.rounded())
      return language.text(
        "Target \(target)% · reserve \(delta) pp",
        "Цель \(target)% · запас \(delta) п.п."
      )
    }
  }
}

private enum PacingColor {
  static let onSchedule = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
  static let activeBoundary = Color(
    red: 84 / 255,
    green: 227 / 255,
    blue: 145 / 255
  )
  static let passedBoundary = Color(
    red: 36 / 255,
    green: 42 / 255,
    blue: 49 / 255
  )
  static let onScheduleNS = NSColor(
    srgbRed: 48 / 255,
    green: 209 / 255,
    blue: 88 / 255,
    alpha: 1
  )
  static let overspentNS = NSColor(
    srgbRed: 255 / 255,
    green: 77 / 255,
    blue: 104 / 255,
    alpha: 1
  )
}

private struct OverspendHatch: View {
  static let color = Color(
    red: 94 / 255,
    green: 38 / 255,
    blue: 53 / 255
  )
  static let glowColor = Color(
    red: 255 / 255,
    green: 77 / 255,
    blue: 104 / 255
  )

  var body: some View {
    Canvas { context, size in
      var path = Path()
      var x = -size.height
      while x < size.width + size.height {
        path.move(to: CGPoint(x: x, y: size.height))
        path.addLine(to: CGPoint(x: x + size.height, y: 0))
        x += 6
      }
      context.stroke(
        path,
        with: .color(Self.color.opacity(0.78)),
        style: StrokeStyle(lineWidth: 2)
      )
    }
    .background(Self.color.opacity(0.2))
  }
}

private struct ErrorRow: View {
  let issue: ProviderIssue
  let lastSuccessAt: Date?
  let language: AppLanguage
  var actionTitle: String?
  var actionDisabled: Bool
  var action: (() -> Void)?

  init(
    issue: ProviderIssue,
    lastSuccessAt: Date?,
    language: AppLanguage,
    actionTitle: String? = nil,
    actionDisabled: Bool = false,
    action: (() -> Void)? = nil
  ) {
    self.issue = issue
    self.lastSuccessAt = lastSuccessAt
    self.language = language
    self.actionTitle = actionTitle
    self.actionDisabled = actionDisabled
    self.action = action
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(
        issue.kind.title(language: language),
        systemImage: issue.kind.systemImage
      )
      .fontWeight(.semibold)
      Text(issue.detail)
        .padding(.leading, 22)
      if let actionTitle, let action {
        Button(actionTitle, action: action)
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(actionDisabled)
          .padding(.leading, 22)
      }
      if let officialState = issue.officialServiceState {
        Label(
          officialState.title(language: language),
          systemImage: ProviderStatusAppearance.systemImage(officialState)
        )
        .foregroundStyle(ProviderStatusAppearance.color(officialState))
        .padding(.leading, 22)
      }
      if let lastSuccessAt {
        TimelineView(.periodic(from: .now, by: 30)) { context in
          Text(
            language.text(
              "Showing cached data from \(DurationText.past(lastSuccessAt.distance(to: context.date), language: language))",
              "Показаны сохранённые данные: \(DurationText.past(lastSuccessAt.distance(to: context.date), language: language))"
            )
          )
          .padding(.leading, 22)
        }
      }
    }
    .font(.callout)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
  }

}

private struct ProviderBurnDownCard: View {
  let provider: Provider
  let color: Color
  @ObservedObject var viewModel: UsageViewModel
  @AppStorage private var isExpanded: Bool

  init(
    provider: Provider,
    color: Color,
    viewModel: UsageViewModel
  ) {
    self.provider = provider
    self.color = color
    _viewModel = ObservedObject(wrappedValue: viewModel)
    _isExpanded = AppStorage(
      wrappedValue: false,
      "burnDownExpanded.\(provider.rawValue)"
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        isExpanded.toggle()
      } label: {
        HStack(spacing: 7) {
          Image(systemName: "chart.line.downtrend.xyaxis")
            .font(.callout)
            .foregroundStyle(color)
          Text("Burn-down")
            .font(.callout.weight(.semibold))
          Spacer()
          if !isExpanded {
            Text(compactForecast)
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
          }
          Image(
            systemName: isExpanded
              ? "chevron.up"
              : "chevron.down"
          )
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if isExpanded {
        switch provider {
        case .codex:
          BurnDownMetricRow(
            label: LimitLabel.weekly(viewModel.language),
            bucket: .codex,
            color: color,
            displayMode: viewModel.codexDisplayMode,
            pacingEnabled: viewModel.weeklyGhostEnabled,
            viewModel: viewModel
          )
        case .claude:
          BurnDownMetricRow(
            label: LimitLabel.weekly(viewModel.language),
            bucket: .claude,
            color: color,
            displayMode: viewModel.claudeDisplayMode,
            pacingEnabled: viewModel.weeklyGhostEnabled,
            viewModel: viewModel
          )
          BurnDownMetricRow(
            label: "Fable",
            bucket: .fable,
            color: color.opacity(0.82),
            displayMode: viewModel.claudeDisplayMode,
            pacingEnabled: viewModel.weeklyGhostEnabled,
            viewModel: viewModel
          )
        }
      }
    }
    .font(.callout)
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .fill(color.opacity(0.08))
    )
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .stroke(color.opacity(0.2), lineWidth: 1)
    }
    .help(
      viewModel.language.text(
        "Current-window history, reset markers, an uncertainty band, and a recent-weighted forecast that learns daily and weekly rhythm",
        "История текущего окна, отметки сбросов, фон погрешности и взвешенный прогноз, который изучает суточный и недельный ритм"
      )
    )
    .transaction { transaction in
      transaction.animation = nil
    }
  }

  private var compactForecast: String {
    let values: [String]
    switch provider {
    case .codex:
      values = [
        "\(LimitLabel.weekly(viewModel.language)) \(ForecastText.value(viewModel.forecast(for: .codex), language: viewModel.language))"
      ]
    case .claude:
      values = [
        "\(LimitLabel.weekly(viewModel.language)) \(ForecastText.value(viewModel.forecast(for: .claude), language: viewModel.language))",
        "Fable \(ForecastText.value(viewModel.forecast(for: .fable), language: viewModel.language))",
      ]
    }
    return values.joined(separator: " · ")
  }
}

private struct BurnDownMetricRow: View {
  let label: String
  let bucket: ForecastBucket
  let color: Color
  let displayMode: LimitDisplayMode
  let pacingEnabled: Bool
  @ObservedObject var viewModel: UsageViewModel
  @State private var hoveredSample: BurnDownHoverSample?

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text(label)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
        Text(
          hoveredSample?.summary(language: viewModel.language)
            ?? forecastText
        )
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      }
      BurnDownChart(
        series: viewModel.history(for: bucket),
        forecast: viewModel.forecast(for: bucket),
        color: color,
        displayMode: displayMode,
        pacingEnabled: pacingEnabled,
        hoveredSample: $hoveredSample
      )
      .frame(height: 40)
    }
  }

  private var forecastText: String {
    ForecastText.value(
      viewModel.forecast(for: bucket),
      language: viewModel.language
    )
  }
}

private struct BurnDownHoverSample: Equatable {
  enum Kind: Equatable {
    case actual(origin: SnapshotOrigin?, isCurrent: Bool)
    case forecast
  }

  let kind: Kind
  let date: Date
  let displayedPercent: Double
  let delta: SnapshotDelta?
  let forecastRange: ClosedRange<Double>?

  func summary(language: AppLanguage) -> String {
    var parts = [
      DateText.snapshotTime(date, language: language),
      kindTitle(language: language),
      percent(displayedPercent),
    ]
    if let delta {
      parts.append(
        delta.isReset
          ? language.text("reset", "сброс")
          : "Δ\(signed(delta.displayedChange))"
      )
    }
    if let forecastRange {
      parts.append(
        "\(percent(forecastRange.lowerBound))–\(percent(forecastRange.upperBound))"
      )
    }
    return parts.joined(separator: " · ")
  }

  private func kindTitle(language: AppLanguage) -> String {
    switch kind {
    case .actual(let origin, let isCurrent):
      if isCurrent {
        return language.text("live", "сейчас")
      }
      return switch origin {
      case .manual:
        language.text("manual", "ручной")
      case .automatic:
        language.text("auto", "авто")
      case nil:
        language.text("snapshot", "снимок")
      }
    case .forecast:
      return language.text("forecast", "прогноз")
    }
  }

  private func percent(_ value: Double) -> String {
    "\(Int(value.rounded()))%"
  }

  private func signed(_ value: Double) -> String {
    let rounded = value.rounded()
    let magnitude =
      abs(value - rounded) < 0.05
      ? String(Int(abs(rounded)))
      : String(format: "%.1f", abs(value))
    let sign = value > 0 ? "+" : value < 0 ? "−" : ""
    return "\(sign)\(magnitude)"
  }
}

private enum ForecastText {
  static func value(
    _ forecast: UsageForecast?,
    language: AppLanguage
  ) -> String {
    guard let forecast else {
      return language.text("collecting ≥2h", "сбор данных ≥2 ч")
    }
    return switch forecast.outcome {
    case .depletes(let at):
      DurationText.compactFuture(
        at.timeIntervalSinceNow,
        language: language
      )
    case .lastsThroughReset:
      language.text("lasts until reset", "хватит до сброса")
    case .stable:
      language.text("stable", "стабильно")
    }
  }
}

private struct BurnDownChart: View {
  let series: UsageHistorySeries
  let forecast: UsageForecast?
  let color: Color
  let displayMode: LimitDisplayMode
  let pacingEnabled: Bool
  @Binding var hoveredSample: BurnDownHoverSample?
  @State private var hoverLocation: CGPoint?

  var body: some View {
    GeometryReader { geometry in
      Canvas { context, size in
        let now = Date()
        let domain = UsageChartDomain.resolve(
          resetAt: series.resetAt,
          forecast: forecast,
          now: now
        )
        let domainStart = domain.start
        let domainEnd = domain.end
        let duration = max(1, domainEnd.timeIntervalSince(domainStart))

        func chartPoint(date: Date, remainingPercent: Double) -> CGPoint {
          let x = max(
            0,
            min(1, date.timeIntervalSince(domainStart) / duration)
          )
          let displayed =
            displayMode == .remaining
            ? remainingPercent
            : 100 - remainingPercent
          let y = 1 - max(0, min(100, displayed)) / 100
          return CGPoint(
            x: size.width * x,
            y: 2 + (size.height - 4) * y
          )
        }

        for fraction in [0.25, 0.5, 0.75] {
          var grid = Path()
          grid.move(to: CGPoint(x: 0, y: size.height * fraction))
          grid.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
          context.stroke(
            grid,
            with: .color(Color.primary.opacity(0.09)),
            lineWidth: 1
          )
        }

        if pacingEnabled, series.resetAt != nil {
          var ideal = Path()
          ideal.move(
            to: chartPoint(
              date: domainStart,
              remainingPercent: 100
            )
          )
          ideal.addLine(
            to: chartPoint(
              date: domainEnd,
              remainingPercent: 0
            )
          )
          context.stroke(
            ideal,
            with: .color(Color.secondary.opacity(0.5)),
            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
          )
        }

        if series.resetAt != nil {
          var windowResetMarker = Path()
          windowResetMarker.move(to: CGPoint(x: 0, y: 0))
          windowResetMarker.addLine(
            to: CGPoint(x: 0, y: size.height)
          )
          context.stroke(
            windowResetMarker,
            with: .color(PacingColor.onSchedule.opacity(0.9)),
            style: StrokeStyle(
              lineWidth: 1.5,
              dash: [2, 2]
            )
          )
        }

        let points = series.points.filter {
          $0.date >= domainStart && $0.date <= domainEnd
        }
        if let first = points.first {
          var actual = Path()
          actual.move(
            to: chartPoint(
              date: first.date,
              remainingPercent: first.remainingPercent
            )
          )
          var previous = first
          for point in points.dropFirst() {
            let pointPosition = chartPoint(
              date: point.date,
              remainingPercent: point.remainingPercent
            )
            let isReset =
              point.remainingPercent - previous.remainingPercent
              >= AdaptiveSnapshotPolicy.resetJumpChange
            if isReset {
              actual.move(to: pointPosition)
              var resetMarker = Path()
              resetMarker.move(
                to: CGPoint(x: pointPosition.x, y: 0)
              )
              resetMarker.addLine(
                to: CGPoint(x: pointPosition.x, y: size.height)
              )
              context.stroke(
                resetMarker,
                with: .color(PacingColor.onSchedule.opacity(0.9)),
                style: StrokeStyle(
                  lineWidth: 1.5,
                  dash: [2, 2]
                )
              )
            } else {
              actual.addLine(to: pointPosition)
            }
            previous = point
          }
          context.stroke(
            actual,
            with: .color(color),
            style: StrokeStyle(
              lineWidth: 2,
              lineCap: .round,
              lineJoin: .round
            )
          )

          if points.count == 1 {
            let point = chartPoint(
              date: first.date,
              remainingPercent: first.remainingPercent
            )
            context.fill(
              Path(
                ellipseIn: CGRect(
                  x: point.x - 2,
                  y: point.y - 2,
                  width: 4,
                  height: 4
                )
              ),
              with: .color(color)
            )
          }
        }

        if let forecast {
          let projection = forecast.projection.filter {
            $0.date >= domainStart && $0.date <= domainEnd
          }
          if projection.count >= 2 {
            var confidenceBand = Path()
            if let first = projection.first {
              confidenceBand.move(
                to: chartPoint(
                  date: first.date,
                  remainingPercent: first.lowerRemainingPercent
                )
              )
            }
            for point in projection.dropFirst() {
              confidenceBand.addLine(
                to: chartPoint(
                  date: point.date,
                  remainingPercent: point.lowerRemainingPercent
                )
              )
            }
            for point in projection.reversed() {
              confidenceBand.addLine(
                to: chartPoint(
                  date: point.date,
                  remainingPercent: point.upperRemainingPercent
                )
              )
            }
            confidenceBand.closeSubpath()
            context.fill(
              confidenceBand,
              with: .color(color.opacity(0.12))
            )

            var projected = Path()
            if let first = projection.first {
              projected.move(
                to: chartPoint(
                  date: first.date,
                  remainingPercent: first.remainingPercent
                )
              )
            }
            for point in projection.dropFirst() {
              projected.addLine(
                to: chartPoint(
                  date: point.date,
                  remainingPercent: point.remainingPercent
                )
              )
            }
            context.stroke(
              projected,
              with: .color(color.opacity(0.78)),
              style: StrokeStyle(
                lineWidth: 1.5,
                lineCap: .round,
                lineJoin: .round,
                dash: [3, 3]
              )
            )
          }
        }

        if let hoverLocation,
          let selection = hoverSelection(
            at: hoverLocation,
            size: size,
            now: now
          )
        {
          var guide = Path()
          guide.move(to: CGPoint(x: selection.point.x, y: 0))
          guide.addLine(
            to: CGPoint(x: selection.point.x, y: size.height)
          )
          context.stroke(
            guide,
            with: .color(Color.primary.opacity(0.34)),
            style: StrokeStyle(lineWidth: 1, dash: [2, 2])
          )
          context.fill(
            Path(
              ellipseIn: CGRect(
                x: selection.point.x - 3,
                y: selection.point.y - 3,
                width: 6,
                height: 6
              )
            ),
            with: .color(Color(nsColor: .windowBackgroundColor))
          )
          context.stroke(
            Path(
              ellipseIn: CGRect(
                x: selection.point.x - 3,
                y: selection.point.y - 3,
                width: 6,
                height: 6
              )
            ),
            with: .color(color),
            lineWidth: 1.5
          )
        }
      }
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case .active(let location):
          hoverLocation = location
          hoveredSample =
            hoverSelection(
              at: location,
              size: geometry.size,
              now: Date()
            )?
            .sample
        case .ended:
          hoverLocation = nil
          hoveredSample = nil
        }
      }
    }
    .background(
      RoundedRectangle(cornerRadius: 5)
        .fill(Color.primary.opacity(0.035))
    )
    .clipShape(RoundedRectangle(cornerRadius: 5))
  }

  private struct HoverSelection {
    let sample: BurnDownHoverSample
    let point: CGPoint
  }

  private func hoverSelection(
    at location: CGPoint,
    size: CGSize,
    now: Date
  ) -> HoverSelection? {
    let domain = UsageChartDomain.resolve(
      resetAt: series.resetAt,
      forecast: forecast,
      now: now
    )
    let domainStart = domain.start
    let domainEnd = domain.end
    let duration = max(1, domainEnd.timeIntervalSince(domainStart))

    func point(date: Date, remainingPercent: Double) -> CGPoint {
      let x = max(
        0,
        min(1, date.timeIntervalSince(domainStart) / duration)
      )
      let displayed =
        displayMode == .remaining
        ? remainingPercent
        : 100 - remainingPercent
      let y = 1 - max(0, min(100, displayed)) / 100
      return CGPoint(
        x: size.width * x,
        y: 2 + (size.height - 4) * y
      )
    }

    let actual = series.points
      .filter { $0.date >= domainStart && $0.date <= domainEnd }
      .sorted { $0.date < $1.date }
    var candidates: [HoverSelection] = actual.indices.map { index in
      let value = actual[index]
      let previous =
        index > actual.startIndex
        ? actual[index - 1]
        : nil
      return HoverSelection(
        sample: BurnDownHoverSample(
          kind: .actual(
            origin: value.origin,
            isCurrent: value.isCurrent
          ),
          date: value.date,
          displayedPercent: displayed(value.remainingPercent),
          delta: previous.flatMap {
            SnapshotDelta.between(
              previousRemaining: $0.remainingPercent,
              currentRemaining: value.remainingPercent,
              mode: displayMode
            )
          } ?? nil,
          forecastRange: nil
        ),
        point: point(
          date: value.date,
          remainingPercent: value.remainingPercent
        )
      )
    }

    if let forecast {
      candidates += forecast.projection
        .filter { $0.date >= domainStart && $0.date <= domainEnd }
        .map { value in
          let range = displayedRange(
            lowerRemaining: value.lowerRemainingPercent,
            upperRemaining: value.upperRemainingPercent
          )
          return HoverSelection(
            sample: BurnDownHoverSample(
              kind: .forecast,
              date: value.date,
              displayedPercent: displayed(
                value.remainingPercent
              ),
              delta: nil,
              forecastRange: range
            ),
            point: point(
              date: value.date,
              remainingPercent: value.remainingPercent
            )
          )
        }
    }

    return candidates.min {
      abs($0.point.x - location.x) < abs($1.point.x - location.x)
    }
  }

  private func displayed(_ remainingPercent: Double) -> Double {
    displayMode == .remaining
      ? remainingPercent
      : 100 - remainingPercent
  }

  private func displayedRange(
    lowerRemaining: Double,
    upperRemaining: Double
  ) -> ClosedRange<Double> {
    let first = displayed(lowerRemaining)
    let second = displayed(upperRemaining)
    return min(first, second)...max(first, second)
  }
}

private struct SnapshotHistoryButton: View {
  let snapshots: [UsageSnapshot]
  let claudeAccount: ClaudeAccountProfile
  let language: AppLanguage
  let codexDisplayMode: LimitDisplayMode
  let claudeDisplayMode: LimitDisplayMode
  let sessionGap: SnapshotSessionGap
  @Binding var isPresented: Bool
  let onClear: () -> Void

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "clock.arrow.circlepath")
        Text("\(language.text("Snapshots", "Снимки")) (\(snapshots.count))")
        Image(systemName: "chevron.right")
          .font(.caption)
      }
      .font(.body.weight(.semibold))
    }
    .buttonStyle(.borderless)
    .help(
      language.text(
        "Open snapshot history",
        "Открыть историю снимков"
      )
    )
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      SnapshotHistoryView(
        snapshots: snapshots,
        claudeAccount: claudeAccount,
        language: language,
        codexDisplayMode: codexDisplayMode,
        claudeDisplayMode: claudeDisplayMode,
        sessionGap: sessionGap,
        onClear: onClear
      )
    }
  }
}

private struct SnapshotHistoryView: View {
  let snapshots: [UsageSnapshot]
  let claudeAccount: ClaudeAccountProfile
  let language: AppLanguage
  let codexDisplayMode: LimitDisplayMode
  let claudeDisplayMode: LimitDisplayMode
  let sessionGap: SnapshotSessionGap
  let onClear: () -> Void
  @State private var isConfirmingClear = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionTitle(
        "\(language.text("Snapshot history", "История снимков")) · Claude \(claudeAccount.pickerTitle(language: language))"
      )
      if snapshots.isEmpty {
        Text(
          language.text(
            "The first snapshot appears after a successful refresh.",
            "Первый снимок появится после успешного обновления."
          )
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      } else {
        SnapshotHistoryHeader()
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(visibleSnapshots.indices, id: \.self) { index in
              if let session = sessionsByEnd[
                visibleSnapshots[index].id
              ] {
                SnapshotSessionSummary(
                  session: session,
                  language: language,
                  codexDisplayMode: codexDisplayMode,
                  claudeDisplayMode: claudeDisplayMode
                )
              }
              SnapshotHistoryRow(
                snapshot: visibleSnapshots[index],
                previousSnapshot: visibleSnapshots.indices.contains(index + 1)
                  ? visibleSnapshots[index + 1]
                  : nil,
                language: language,
                codexDisplayMode: codexDisplayMode,
                claudeDisplayMode: claudeDisplayMode
              )
              if sessionsByStart[visibleSnapshots[index].id] != nil {
                Rectangle()
                  .fill(Color.primary.opacity(0.28))
                  .frame(height: 2)
              } else {
                Divider()
              }
            }
          }
          .padding(.trailing, 10)
        }
        .frame(height: min(CGFloat(snapshots.prefix(10).count) * 34, 340))
      }
      if isConfirmingClear {
        VStack(alignment: .leading, spacing: 8) {
          Text(
            language.text(
              "Clear all local snapshots? This also resets the forecast.",
              "Очистить все локальные снимки? Прогноз также будет сброшен."
            )
          )
          .font(.callout)
          HStack {
            Spacer()
            Button(language.text("Cancel", "Отмена")) {
              isConfirmingClear = false
            }
            Button(
              language.text("Clear", "Очистить"),
              role: .destructive
            ) {
              isConfirmingClear = false
              onClear()
            }
          }
        }
        .padding(10)
        .background(
          RoundedRectangle(cornerRadius: 8)
            .fill(Color.red.opacity(0.08))
        )
        .overlay {
          RoundedRectangle(cornerRadius: 8)
            .stroke(Color.red.opacity(0.25), lineWidth: 1)
        }
      } else {
        HStack {
          Spacer()
          Button(role: .destructive) {
            isConfirmingClear = true
          } label: {
            Label(
              language.text("Clear", "Очистить"),
              systemImage: "trash"
            )
          }
          .buttonStyle(.borderless)
          .disabled(snapshots.isEmpty)
          Spacer()
        }
      }
    }
    .padding(12)
    .frame(width: 534)
  }

  private var visibleSnapshots: [UsageSnapshot] {
    Array(snapshots.prefix(168))
  }

  private var activitySessions: [SnapshotActivitySession] {
    SnapshotSessionAnalyzer.sessions(
      from: visibleSnapshots,
      inactivityGap: sessionGap.seconds
    )
  }

  private var sessionsByEnd: [UUID: SnapshotActivitySession] {
    Dictionary(
      uniqueKeysWithValues: activitySessions.map {
        ($0.endSnapshotID, $0)
      }
    )
  }

  private var sessionsByStart: [UUID: SnapshotActivitySession] {
    Dictionary(
      uniqueKeysWithValues: activitySessions.map {
        ($0.startSnapshotID, $0)
      }
    )
  }
}

private struct SnapshotSessionSummary: View {
  let session: SnapshotActivitySession
  let language: AppLanguage
  let codexDisplayMode: LimitDisplayMode
  let claudeDisplayMode: LimitDisplayMode

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Label(
          language.text("Inferred session", "Сессия (оценка)"),
          systemImage: "bolt.fill"
        )
        .font(.footnote.weight(.semibold))
        Spacer()
        Text(timeSummary)
          .font(.footnote.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      HStack(spacing: 8) {
        Color.clear.frame(width: 14, height: 1)
        Text("Σ")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 96, alignment: .leading)
        SnapshotSessionDelta(
          consumption: session.consumption.codexWeekly,
          mode: codexDisplayMode,
          color: BrandColor.codex
        )
        SnapshotSessionDelta(
          consumption: session.consumption.claudeSession,
          mode: claudeDisplayMode,
          color: BrandColor.claude
        )
        SnapshotSessionDelta(
          consumption: session.consumption.claudeWeekly,
          mode: claudeDisplayMode,
          color: BrandColor.claude
        )
        SnapshotSessionDelta(
          consumption: session.consumption.claudeFable,
          mode: claudeDisplayMode,
          color: BrandColor.claude
        )
      }
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 7)
    .background(Color.primary.opacity(0.045))
    .overlay(alignment: .top) {
      Rectangle()
        .fill(Color.primary.opacity(0.28))
        .frame(height: 2)
    }
  }

  private var timeSummary: String {
    let prefix = session.startIsEstimated ? "≈ " : ""
    let range = DateText.sessionRange(
      from: session.startedAt,
      to: session.endedAt,
      language: language
    )
    let duration = SessionDurationText.value(
      session.endedAt.timeIntervalSince(session.startedAt),
      language: language
    )
    return "\(prefix)\(range) · \(duration)"
  }
}

private struct SnapshotSessionDelta: View {
  let consumption: Double
  let mode: LimitDisplayMode
  let color: Color

  var body: some View {
    Text(text)
      .font(.footnote.monospacedDigit().weight(.semibold))
      .foregroundStyle(color)
      .frame(width: 86, alignment: .trailing)
  }

  private var text: String {
    let displayed = mode == .remaining ? -consumption : consumption
    let rounded = displayed.rounded()
    let magnitude =
      abs(displayed - rounded) < 0.05
      ? String(Int(abs(rounded)))
      : String(format: "%.1f", abs(displayed))
    let sign = displayed > 0 ? "+" : displayed < 0 ? "−" : ""
    return "\(sign)\(magnitude)"
  }
}

private enum SessionDurationText {
  static func value(
    _ interval: TimeInterval,
    language: AppLanguage
  ) -> String {
    let minutes = max(0, Int(interval / 60))
    let hours = minutes / 60
    let remainingMinutes = minutes % 60
    if hours == 0 {
      return language.text(
        "\(remainingMinutes)m",
        "\(remainingMinutes)м"
      )
    }
    return language.text(
      "\(hours)h \(remainingMinutes)m",
      "\(hours)ч \(remainingMinutes)м"
    )
  }
}

private struct SnapshotHistoryRow: View {
  let snapshot: UsageSnapshot
  let previousSnapshot: UsageSnapshot?
  let language: AppLanguage
  let codexDisplayMode: LimitDisplayMode
  let claudeDisplayMode: LimitDisplayMode

  var body: some View {
    HStack(spacing: 8) {
      SnapshotOriginIcon(origin: snapshot.origin, language: language)
      Text(DateText.snapshotTime(snapshot.capturedAt, language: language))
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 96, alignment: .leading)
      SnapshotHistoryValue(
        remaining: snapshot.codexWeeklyRemaining,
        previousRemaining: previousSnapshot?.codexWeeklyRemaining,
        mode: codexDisplayMode,
        color: BrandColor.codex,
        resetKind: snapshot.codexResetKind
      )
      SnapshotHistoryValue(
        remaining: snapshot.claudeSessionRemaining,
        previousRemaining: previousSnapshot?.claudeSessionRemaining,
        mode: claudeDisplayMode,
        color: BrandColor.claude
      )
      SnapshotHistoryValue(
        remaining: snapshot.claudeWeeklyRemaining,
        previousRemaining: previousSnapshot?.claudeWeeklyRemaining,
        mode: claudeDisplayMode,
        color: BrandColor.claude
      )
      SnapshotHistoryValue(
        remaining: snapshot.claudeFableRemaining,
        previousRemaining: previousSnapshot?.claudeFableRemaining,
        mode: claudeDisplayMode,
        color: BrandColor.claude
      )
    }
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct SnapshotHistoryHeader: View {
  var body: some View {
    HStack(spacing: 8) {
      Color.clear.frame(width: 14, height: 1)
      Color.clear.frame(width: 96, height: 1)
      column("Weekly", color: BrandColor.codex)
      column("5h", color: BrandColor.claude)
      column("Weekly", color: BrandColor.claude)
      column("Fable", color: BrandColor.claude)
    }
    .padding(.top, 2)
    .padding(.bottom, 3)
    .padding(.trailing, 10)
  }

  private func column(_ title: String, color: Color) -> some View {
    HStack(spacing: 3) {
      Text(title)
        .fixedSize()
        .frame(width: 38, alignment: .trailing)
      Color.clear.frame(width: 34, height: 1)
    }
    .font(.footnote.weight(.semibold))
    .foregroundStyle(color)
    .frame(width: 86, alignment: .trailing)
  }
}

private struct SnapshotOriginIcon: View {
  let origin: SnapshotOrigin?
  let language: AppLanguage

  var body: some View {
    Image(systemName: systemImage)
      .font(.caption)
      .foregroundStyle(.secondary)
      .frame(width: 14)
      .help(helpText)
  }

  private var systemImage: String {
    switch origin {
    case .manual:
      "camera"
    case .automatic:
      "clock.arrow.circlepath"
    case nil:
      "minus"
    }
  }

  private var helpText: String {
    switch origin {
    case .manual:
      language.text("Manual snapshot", "Ручной снимок")
    case .automatic:
      language.text("Automatic snapshot", "Автоматический снимок")
    case nil:
      language.text("Legacy snapshot", "Старый снимок")
    }
  }
}

private struct SnapshotHistoryValue: View {
  let remaining: Double?
  let previousRemaining: Double?
  let mode: LimitDisplayMode
  let color: Color
  var resetKind: CodexResetKind? = nil

  var body: some View {
    HStack(spacing: 3) {
      Text(percent)
        .foregroundStyle(color)
        .frame(width: 38, alignment: .trailing)
      Text(delta.map(deltaText) ?? "")
        .foregroundStyle(deltaColor)
        .fixedSize()
        .frame(width: 34, alignment: .trailing)
    }
    .font(.footnote.monospacedDigit().weight(.medium))
    .frame(width: 86, alignment: .trailing)
  }

  private var percent: String {
    guard let remaining else { return "—" }
    let value = mode == .remaining ? remaining : 100 - remaining
    return "\(Int(value.rounded()))%"
  }

  private var delta: SnapshotDelta? {
    SnapshotDelta.between(
      previousRemaining: previousRemaining,
      currentRemaining: remaining,
      mode: mode
    )
  }

  private var deltaColor: Color {
    delta?.isReset == true
      ? .green
      : Color.primary.opacity(0.82)
  }

  private func deltaText(_ delta: SnapshotDelta) -> String {
    let value = delta.displayedChange
    let rounded = value.rounded()
    let magnitude =
      abs(value - rounded) < 0.05
      ? String(Int(abs(rounded)))
      : String(format: "%.1f", abs(value))
    let sign = value > 0 ? "+" : value < 0 ? "−" : ""
    let marker =
      delta.isReset
      ? resetKind.map { " \($0.marker)" } ?? ""
      : ""
    return "\(sign)\(magnitude)\(marker)"
  }
}

private enum DurationText {
  static func past(_ interval: TimeInterval, language: AppLanguage) -> String {
    let seconds = max(0, Int(interval.rounded(.down)))
    if seconds < 60 {
      return language.text("\(seconds)s ago", "\(seconds) сек назад")
    }
    if seconds < 3600 {
      return language.text("\(seconds / 60)m ago", "\(seconds / 60) мин назад")
    }
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    if minutes == 0 {
      return language.text("\(hours)h ago", "\(hours) ч назад")
    }
    return language.text(
      "\(hours)h \(minutes)m ago",
      "\(hours) ч \(minutes) мин назад"
    )
  }

  static func future(_ interval: TimeInterval, language: AppLanguage) -> String {
    let seconds = max(0, Int(interval.rounded(.up)))
    if seconds < 60 {
      return language.text("in \(seconds)s", "через \(seconds) сек")
    }
    let minutes = seconds / 60
    let remainingSeconds = seconds % 60
    if minutes < 60 {
      return language.text(
        "in \(minutes)m \(remainingSeconds)s",
        "через \(minutes) мин \(remainingSeconds) сек"
      )
    }
    return language.text(
      "in \(minutes / 60)h \(minutes % 60)m",
      "через \(minutes / 60) ч \(minutes % 60) мин"
    )
  }

  static func compactFuture(_ interval: TimeInterval, language: AppLanguage) -> String {
    let seconds = max(0, Int(interval.rounded(.up)))
    let days = seconds / 86_400
    let hours = (seconds % 86_400) / 3_600
    if days > 0 {
      return language.text("in \(days)d \(hours)h", "через \(days)д \(hours)ч")
    }
    let minutes = (seconds % 3_600) / 60
    if hours > 0 {
      return language.text("in \(hours)h \(minutes)m", "через \(hours)ч \(minutes)м")
    }
    return language.text("in \(minutes)m", "через \(minutes)м")
  }
}

private enum ResetText {
  static func relative(
    to reset: Date,
    now: Date = Date(),
    language: AppLanguage
  ) -> String {
    let seconds = max(0, Int(reset.timeIntervalSince(now).rounded(.up)))
    let days = seconds / 86_400
    if days > 0 {
      return language.text(
        "in \(days) \(days == 1 ? "day" : "days")",
        "через \(days) \(russianDayWord(days))"
      )
    }

    if seconds < 60 {
      return language.text("in less than a minute", "меньше чем через минуту")
    }
    if seconds < 3600 {
      return language.text(
        "in \(max(1, seconds / 60)) min",
        "через \(max(1, seconds / 60)) мин"
      )
    }
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    if minutes == 0 {
      return language.text("in \(hours)h", "через \(hours) ч")
    }
    return language.text(
      "in \(hours)h \(minutes)m",
      "через \(hours) ч \(minutes) мин"
    )
  }

  private static func russianDayWord(_ days: Int) -> String {
    let tens = days % 100
    let ones = days % 10
    if tens >= 11, tens <= 14 {
      return "дней"
    }
    switch ones {
    case 1: return "день"
    case 2...4: return "дня"
    default: return "дней"
    }
  }
}

private enum DateText {
  static func resetTime(_ date: Date, language: AppLanguage) -> String {
    formatter(language: language, format: nil).string(from: date)
  }

  static func snapshotTime(_ date: Date, language: AppLanguage) -> String {
    formatter(
      language: language,
      format: language == .english ? "MMM d HH:mm" : "d MMM HH:mm"
    )
    .string(from: date)
  }

  static func bankedResetExpiry(
    _ date: Date,
    language: AppLanguage
  ) -> String {
    formatter(
      language: language,
      format: language == .english ? "MMM d, yyyy HH:mm" : "d MMM yyyy, HH:mm"
    )
    .string(from: date)
  }

  static func sessionRange(
    from start: Date,
    to end: Date,
    language: AppLanguage
  ) -> String {
    let calendar = Calendar.current
    let startText = snapshotTime(start, language: language)
    let endText: String
    if calendar.isDate(start, inSameDayAs: end) {
      endText = formatter(language: language, format: "HH:mm")
        .string(from: end)
    } else {
      endText = snapshotTime(end, language: language)
    }
    return "\(startText)–\(endText)"
  }

  private static func formatter(language: AppLanguage, format: String?) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: language == .english ? "en_US" : "ru_RU")
    if let format {
      formatter.dateFormat = format
    } else {
      formatter.dateStyle = .none
      formatter.timeStyle = .short
    }
    return formatter
  }
}

private func displayPercent(_ value: LimitValue, mode: LimitDisplayMode) -> Double {
  mode == .remaining ? value.remainingPercent : value.usedPercent
}
