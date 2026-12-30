# Offline reset forecast validation

Run on macOS with the repo's Swift toolchain. The runner compiles `App/ResetForecast.swift`, reads one JSON document from standard input, and prints JSON to standard output. It does not start the app, read the app ledger, collect telemetry, or use the network.

```sh
Scripts/test-resets.sh forecast
Scripts/validate-reset-forecast.sh < observations.json
```

## Input

Use one file for one consistently defined anonymous series for a provider, plan and weekly quota window. Run separate files for different scopes or materially different quota definitions. Keep provenance in a separate evidence note. Pass only public or synthetic observations with no account identifiers, raw provider records, or user data.

```json
{
  "source": "synthetic",
  "observations": [
    {
      "start": "2026-07-01T00:00:00Z",
      "recordedAt": "2026-07-02T00:05:00Z",
      "reliable": true,
      "events": []
    },
    {
      "start": "2026-07-02T00:00:00Z",
      "recordedAt": "2026-07-03T00:05:00Z",
      "reliable": true,
      "events": [
        {"id": 1, "occurredAt": "2026-07-02T16:30:00Z", "kind": "confirmedAutomaticBonus"}
      ]
    }
  ],
  "queries": [
    {
      "asOf": "2026-07-04T00:00:00Z",
      "schedule": {"knownAt": "2026-07-03T23:55:00Z", "basis": "nextRenewal", "nextRenewal": "2026-07-06T16:30:00Z"}
    }
  ]
}
```

- Set `source` to `synthetic` or `publicEvidence`. All times use whole-second ISO 8601 UTC. Day spans are half-open from midnight to the next midnight.
- Mark a day reliable only when there is affirmative evidence covering the entire span for that weekly allowance and the source would have detected any automatic reset. An empty event list on a reliable day means no bonus and no competing event. Omit unobserved days or mark them unreliable. Silence in announcements, a status page without an incident, ambiguous quota changes, and isolated readings cannot establish a no-reset day.
- Include applicable `scheduledRenewal`, `redemption`, `grant` or `unknown` events. Each excludes its day from scoring. Mark all affected days unreliable when an ambiguous event straddles a date boundary. Use `confirmedAutomaticBonus` only with evidence of a provider-applied unscheduled reset to the specific allowance. Deduplicate events with stable unsigned integer IDs.
- Preserve immutable day versions as separate observations, with `recordedAt` set to the actual time that coverage and classification were known, at or after the day ended. Preserve the earlier version when a classification is revised. If evidence exists only in hindsight, use its actual later availability. Do not copy the event time into `recordedAt`.
- Use the as-of scheduled weekly renewal timestamp and its availability time. Set the schedule to null if it is missing, stale or uncertain. Use the explicit basis `noRenewalDuringForecast` only when the schedule establishes no renewal during the target span. The runner treats evidence learned after the query as unknown. At midnight UTC the target is that day. For any other query time, the target starts at the next UTC midnight.

## Read the results

The model uses up to 84 days for training and the immediately following 84 days for chronological validation. Labels for training freeze at the split, while validation uses only knowledge available at the query. A still-open day is excluded. Read the eligible, possible and bonus counts for both periods and for matching validation weekdays. The example above must return `insufficientCoverage`, with no probability or evaluation.

For each query, a suppression reason takes the place of a probability when a gate fails. The minimum per half is 56 eligible days, including at least eight positives and eight negatives. Training needs at least eight days matching the target weekday. Each 42-day validation portion needs 28 eligible days and four matching weekdays, and the final complete week needs at least four eligible days. Unknown schedules and scheduled renewals also suppress output.

Where available, compare Brier scores for the model, the frozen pooled training rate, and an always-zero baseline. Lower is better. Inspect maximum calibration error, false positives among negatives, and false alarms among alarms at the model's 0.25 threshold. Metrics may accompany a suppressed estimate. The focused suite exercises numeric scores, chronological splits, noisy and contradictory history, sparse and stale coverage, schedule boundaries, calibration, false alarms, and when revised evidence becomes available.

## Verify against new observations

Once suitable public observations exist, freeze the code and predeclare query times over a later, contiguous evaluation period. Prepare one as-of schedule per query and retain every query, including abstentions. After the test dates close, independently label the target days using the same evidence rules. Keep unobserved and competing-event target days out of the denominator and count them separately. Run with only the inputs available at each query, or use the same immutable dataset with true availability timestamps.

On eligible target days, report forecast coverage, suppression reasons, and the event rate. On the same days with emitted estimates, compare Brier scores against the pooled training rate for each query and the always-zero baseline. Report observed rates by forecast probability and false-alarm counts with both denominators. Give counts and uncertainty, and treat shared campaign days and overlapping rolling windows as dependent. Keep performance claims withheld when scored positives, negatives, or coverage are too sparse, or when evidence comes from one campaign or policy regime. The model's reported validation scores are for its internal holdout and cannot replace this later check.
