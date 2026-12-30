import Foundation

@main
enum ValidateResetForecast {
    private static let day: TimeInterval = 86_400

    private struct Input: Decodable {
        enum Source: String, Codable {
            case synthetic
            case publicEvidence
        }

        let source: Source
        let observations: [Observation]
        let queries: [Query]
    }

    private struct Observation: Decodable {
        let start: Date
        let recordedAt: Date
        let reliable: Bool
        let events: [Event]
    }

    private struct Event: Decodable {
        enum Kind: String, Decodable {
            case confirmedAutomaticBonus, scheduledRenewal, redemption, grant, unknown

            var modelKind: ResetForecast.Event.Kind {
                switch self {
                case .confirmedAutomaticBonus: .confirmedAutomaticBonus
                case .scheduledRenewal: .scheduledRenewal
                case .redemption: .redemption
                case .grant: .grant
                case .unknown: .unknown
                }
            }
        }

        let id: UInt
        let occurredAt: Date
        let kind: Kind
    }

    private struct Query: Decodable {
        let asOf: Date
        let schedule: Schedule?
    }

    private struct Schedule: Decodable {
        enum Basis: String, Decodable {
            case noRenewalDuringForecast, nextRenewal
        }

        let knownAt: Date
        let basis: Basis
        let nextRenewal: Date?

        var isValid: Bool {
            guard ValidateResetForecast.valid(knownAt) else { return false }
            switch basis {
            case .noRenewalDuringForecast: return nextRenewal == nil
            case .nextRenewal: return nextRenewal.map(ValidateResetForecast.valid) ?? false
            }
        }

        func modelSchedule(asOf: Date) -> ResetForecast.RenewalSchedule {
            guard knownAt <= asOf else { return .unknown }
            switch basis {
            case .noRenewalDuringForecast: return .noRenewalDuringForecast
            case .nextRenewal: return nextRenewal.map(ResetForecast.RenewalSchedule.nextRenewal) ?? .unknown
            }
        }
    }

    private struct Output: Encodable {
        let source: Input.Source
        let forecasts: [Forecast]
    }

    private struct Forecast: Encodable {
        let asOf: Date
        let targetDay: Date
        let probability: Double?
        let suppression: String?
        let training: Coverage
        let validation: Coverage
        let matchingValidation: Coverage
        let evaluation: Evaluation?

        init(query: Query, result: ResetForecast.Result) {
            asOf = query.asOf
            let day = ValidateResetForecast.day
            targetDay = Date(timeIntervalSince1970: ceil(asOf.timeIntervalSince1970 / day) * day)
            switch result.outcome {
            case .probability(let value):
                probability = value
                suppression = nil
            case .suppressed(let reason):
                probability = nil
                suppression = String(describing: reason)
            }
            training = Coverage(result.training)
            validation = Coverage(result.validation)
            matchingValidation = Coverage(result.matchingValidation)
            evaluation = result.evaluation.map(Evaluation.init)
        }
    }

    private struct Coverage: Encodable {
        let eligibleDays: Int
        let possibleDays: Int
        let bonusDays: Int

        init(_ value: ResetForecast.Coverage) {
            eligibleDays = value.eligibleDays
            possibleDays = value.possibleDays
            bonusDays = value.bonusDays
        }
    }

    private struct Evaluation: Encodable {
        let modelBrierScore: Double
        let historicalBrierScore: Double
        let noBonusBrierScore: Double
        let maximumCalibrationError: Double
        let falsePositiveRate: Double
        let falseAlarmShare: Double

        init(_ value: ResetForecast.Evaluation) {
            modelBrierScore = value.modelBrierScore
            historicalBrierScore = value.historicalBrierScore
            noBonusBrierScore = value.noBonusBrierScore
            maximumCalibrationError = value.maximumCalibrationError
            falsePositiveRate = value.falsePositiveRate
            falseAlarmShare = value.falseAlarmShare
        }
    }

    private static func valid(_ date: Date) -> Bool {
        date >= .distantPast && date <= .distantFuture
    }

    static func main() {
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let input = try decoder.decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
            let scope = ResetForecast.Scope(providerID: "offline", planID: "offline", accountID: "anonymous")
            let history = try input.observations.enumerated().map { index, observation in
                let end = observation.start.addingTimeInterval(day)
                guard valid(observation.start), valid(observation.recordedAt),
                      observation.start.timeIntervalSince1970.truncatingRemainder(dividingBy: day) == 0,
                      observation.recordedAt >= end,
                      observation.events.allSatisfy({ (observation.start..<end).contains($0.occurredAt) }) else {
                    throw ValidationError("Invalid day, recording time, or event time at observation \(index + 1).")
                }
                return ResetForecast.ObservedDay(
                    scope: scope, start: observation.start, recordedAt: observation.recordedAt,
                    reliable: observation.reliable, events: observation.events.map {
                        .init(id: String($0.id), occurredAt: $0.occurredAt, kind: $0.kind.modelKind)
                    }
                )
            }
            guard !input.queries.isEmpty else { throw ValidationError("Expected at least one query.") }
            let forecasts = try input.queries.enumerated().map { index, query in
                guard valid(query.asOf), query.schedule?.isValid != false else {
                    throw ValidationError("Invalid query or schedule time at query \(index + 1).")
                }
                let schedule = query.schedule?.modelSchedule(asOf: query.asOf) ?? .unknown
                return Forecast(query: query, result: ResetForecast.predict(
                    scope: scope, asOf: query.asOf, schedule: schedule, history: history
                ))
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let output = try encoder.encode(Output(source: input.source, forecasts: forecasts))
            FileHandle.standardOutput.write(output + Data([10]))
        } catch {
            let message = (error as? ValidationError)?.message ?? "Invalid forecast JSON. See Scripts/validate-reset-forecast.md."
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(2)
        }
    }

    private struct ValidationError: Error {
        let message: String

        init(_ message: String) {
            self.message = message
        }
    }
}
