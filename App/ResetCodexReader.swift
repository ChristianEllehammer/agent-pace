import Foundation

/// Codex CLI's supported read-only app-server RPC. Only these projected fields are kept.
enum ResetCodexReader {
    static let request: Data = {
        let lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"agentpace","version":"1.0"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"#,
            ""
        ]
        return Data(lines.joined(separator: "\n").utf8)
    }()

    struct Window: Decodable, Sendable {
        let usedPercent: Double?
        let windowDurationMins: Int?
        let resetsAt: Double?

        private enum CodingKeys: String, CodingKey {
            case usedPercent, windowDurationMins, windowMinutes, resetsAt
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            usedPercent = try values.decodeIfPresent(Double.self, forKey: .usedPercent)
            windowDurationMins = try values.decodeIfPresent(Int.self, forKey: .windowDurationMins)
                ?? values.decodeIfPresent(Int.self, forKey: .windowMinutes)
            resetsAt = try values.decodeIfPresent(Double.self, forKey: .resetsAt)
        }
    }

    struct Limits: Decodable, Sendable {
        let primary: Window?
        let secondary: Window?
        let planType: String?

        private enum CodingKeys: String, CodingKey { case primary, secondary, planType }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            primary = try? values.decode(Window.self, forKey: .primary)
            secondary = try? values.decode(Window.self, forKey: .secondary)
            planType = try? values.decode(String.self, forKey: .planType)
        }

        var windows: [(kind: ResetWindow, window: Window)] {
            let recognized: [(kind: ResetWindow, window: Window)] = [primary, secondary].compactMap { window in
                guard let window, let duration = window.windowDurationMins,
                      let kind = ResetWindow(codexDurationMinutes: duration),
                      let used = window.usedPercent, (0...100).contains(used) else { return nil }
                return (kind, window)
            }
            // Session and Monthly share the primary display slot. Conflicting readings
            // for either slot are ambiguous, regardless of their order in the reply.
            return recognized.filter { entry in
                recognized.filter { ($0.kind == .weekly) == (entry.kind == .weekly) }.count == 1
            }
        }
    }

    struct Reading: Sendable {
        let limits: Limits?
        let scope: ResetScope
        let credits: ResetCreditCheck

        var quotaReadings: [ResetWindowReading] {
            (limits?.windows ?? []).compactMap { kind, window in
                guard let used = window.usedPercent, let duration = window.windowDurationMins else { return nil }
                return ResetWindowReading(window: kind, leftPercent: 100 - used, windowMinutes: duration,
                                          resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) },
                                          observedAt: credits.checkedAt)
            }
        }
    }

    private struct Response: Decodable {
        let id: Int?
        let result: Payload?
    }

    private struct Payload: Decodable {
        let rateLimits: Limits?
        let accountID: String?
        let summary: Summary?

        private enum CodingKeys: String, CodingKey {
            case rateLimits
            case accountID = "accountId"
            case summary = "rateLimitResetCredits"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            rateLimits = try? values.decode(Limits.self, forKey: .rateLimits)
            accountID = try? values.decode(String.self, forKey: .accountID)
            summary = try? values.decode(Summary.self, forKey: .summary)
        }
    }

    private struct Summary: Decodable {
        static let maximumDetails = 32
        let count: Int
        let details: [Detail]?

        private enum CodingKeys: String, CodingKey { case availableCount, credits }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            count = try values.decode(Int.self, forKey: .availableCount)
            guard var rows = try? values.nestedUnkeyedContainer(forKey: .credits) else {
                details = nil
                return
            }
            var parsed: [Detail] = []
            while !rows.isAtEnd, rows.currentIndex < Self.maximumDetails {
                let row = try rows.superDecoder()
                if let detail = try? Detail(from: row) { parsed.append(detail) }
            }
            details = parsed
        }
    }

    private struct Detail: Decodable {
        let id: String
        let type: String
        let status: String
        let grantedAt: Double?
        let expiry: ResetExpiry

        private enum CodingKeys: String, CodingKey {
            case id, status, grantedAt, expiresAt
            case type = "resetType"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            type = try values.decode(String.self, forKey: .type)
            status = try values.decode(String.self, forKey: .status)
            grantedAt = try? values.decode(Double.self, forKey: .grantedAt)
            if let epoch = try? values.decode(Double.self, forKey: .expiresAt), epoch > 0, epoch.isFinite {
                expiry = .deadline(Date(timeIntervalSince1970: epoch))
            } else if (try? values.decodeNil(forKey: .expiresAt)) == true {
                expiry = .none
            } else {
                expiry = .unknown
            }
        }
    }

    private struct Envelope: Decodable {
        let id: Int?
    }

    static func isReadReply(_ line: String) -> Bool {
        (try? JSONDecoder().decode(Envelope.self, from: Data(line.utf8)))?.id == 2
    }

    static func decode(_ data: Data, profile: ResetProfileKey, at now: Date) -> Reading? {
        let decoder = JSONDecoder()
        for line in data.split(separator: 0x0A) {
            guard let reply = try? decoder.decode(Response.self, from: Data(line)), reply.id == 2,
                  let payload = reply.result else { continue }
            let plan = ResetPlan(providerValue: payload.rateLimits?.planType)
            let scope = ResetScope(profile: profile, providerAccountKey: payload.accountID.flatMap { accountID in
                guard !accountID.isEmpty, accountID.utf8.count <= 256, accountID.unicodeScalars.allSatisfy({
                    !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)
                }) else { return nil }
                return resetEvidenceKey("codex-account", profile.key, accountID)
            }, plan: plan, unrecognizedPlanKey: payload.rateLimits?.planType.flatMap {
                plan == .unknown ? resetEvidenceKey("codex-plan", $0) : nil
            })
            var check = ResetCreditCheck.unavailable(at: now)
            if let summary = payload.summary, summary.count >= 0 {
                guard let accountKey = scope.providerAccountKey else {
                    let count = ResetCreditCheck(checkedAt: now, availableCount: summary.count,
                                                detailCompleteness: .unavailable, details: [])
                    return Reading(limits: payload.rateLimits, scope: scope, credits: count)
                }
                var seen: Set<String> = []
                let details = (summary.details ?? []).compactMap { detail -> ResetCredit? in
                    guard detail.status == "available", !detail.id.isEmpty else { return nil }
                    let id = resetEvidenceKey("codex-credit", profile.key, accountKey, detail.id)
                    guard seen.insert(id).inserted else { return nil }
                    let grant = detail.grantedAt.flatMap { epoch -> Date? in
                        guard epoch > 0, epoch.isFinite, epoch <= now.timeIntervalSince1970 else { return nil }
                        return Date(timeIntervalSince1970: epoch)
                    }
                    // The protocol reports the full-reset type, not offer-specific windows.
                    // Infer coverage only for the explicit plan tiers in OpenAI's reset documentation.
                    let coverage = detail.type == "codexRateLimits" ? Self.coverage(plan: plan) : .unknown
                    return ResetCredit(id: id, coverage: coverage, grantedAt: grant, expiry: detail.expiry,
                                       source: .codexAppServer)
                }
                let complete = summary.details != nil && details.count == summary.count
                check = ResetCreditCheck(checkedAt: now, availableCount: summary.count, detailCompleteness:
                                            summary.details == nil ? .unavailable : (complete ? .complete : .partial),
                                         details: details.count <= summary.count ? details : [])
            }
            return Reading(limits: payload.rateLimits, scope: scope, credits: check)
        }
        return nil
    }

    private static func coverage(plan: ResetPlan) -> ResetCoverage {
        switch plan {
        case .go: .monthly
        case .plus, .businessStandard: .sessionAndWeekly
        case .pro100, .pro200, .pro500, .businessPremium: .weekly
        default: .unknown
        }
    }

    static func read(account: ProviderAccount, at now: Date) async -> Reading? {
        guard !AppVariant.isDev, account.isDefault || account.expandedConfigDirectoryURL != nil,
              let profile = ResetProfileKey(account: account), profile.provider == .codex,
              let binary = SecureSubprocess.resolveTrustedBinary("codex") else { return nil }
        let environment = account.expandedConfigDirectoryURL.map { ["CODEX_HOME": $0.path] } ?? [:]
        guard let data = await SecureSubprocess.runAsync(binary: binary, arguments: ["app-server"], stdinData: request,
            timeoutSeconds: 6, environmentOverrides: environment, stopWhenLineMatches: { isReadReply($0) }) else { return nil }
        return decode(data, profile: profile, at: now)
    }
}
