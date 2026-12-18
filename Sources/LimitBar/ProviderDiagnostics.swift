import Foundation

enum ProviderIssueClassifier {
    static func kind(for error: Error) -> ProviderIssueKind {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet,
                 .networkConnectionLost,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .dnsLookupFailed,
                 .internationalRoamingOff,
                 .dataNotAllowed:
                return .offline
            case .timedOut:
                return .providerUnavailable
            default:
                return .unknown
            }
        }

        guard let error = error as? LimitBarError else {
            return .unknown
        }
        switch error {
        case .credentialsLocked:
            return .credentialAccess
        case .notAuthenticated:
            return .authentication
        case .executableNotFound, .localClientFailure, .credentialTimeout,
             .rpcTimeout, .rpcClosed:
            return .localClient
        case .malformedResponse:
            return .invalidResponse
        case let .http(code, _):
            if code == 401 || code == 403 {
                return .authentication
            }
            if code == 429 {
                return .rateLimited
            }
            if code >= 500 {
                return .providerUnavailable
            }
            return .unknown
        }
    }

    static func shouldCheckOfficialStatus(for error: Error) -> Bool {
        let kind = kind(for: error)
        return kind == .providerUnavailable || kind == .rateLimited
    }
}

struct ProviderStatusReport: Equatable, Sendable {
    let state: OfficialServiceState
}

enum ProviderStatusReportParser {
    private struct StatusPageResponse: Decodable {
        struct Status: Decodable {
            let indicator: String
        }

        let status: Status
    }

    static func parse(_ data: Data) throws -> ProviderStatusReport? {
        let response = try JSONDecoder().decode(StatusPageResponse.self, from: data)
        guard
            let state = ProviderStatusIndicatorParser.state(
                for: response.status.indicator
            )
        else {
            return nil
        }

        return ProviderStatusReport(state: state)
    }
}

struct ProviderStatusClient: Sendable {

    func fetch(for provider: Provider) async -> ProviderStatusReport? {
        let urlString = switch provider {
        case .codex:
            "https://status.openai.com/api/v2/summary.json"
        case .claude:
            "https://status.anthropic.com/api/v2/summary.json"
        }
        guard let url = URL(string: urlString) else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode)
            else {
                return nil
            }
            return try ProviderStatusReportParser.parse(data)
        } catch {
            return nil
        }
    }
}

enum ProviderStatusIndicatorParser {
    static func state(for indicator: String) -> OfficialServiceState? {
        switch indicator.lowercased() {
        case "none":
            .operational
        case "minor":
            .degraded
        case "major", "critical":
            .outage
        default:
            nil
        }
    }
}
