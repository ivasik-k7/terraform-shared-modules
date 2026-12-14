# Costs: synthetics

| | |
|---|---|
| Region | EU (London), eu-west-2; US East (N. Virginia) where marked |
| Currency | USD, before tax and discounts |
| Pricing date | 2026-12-14. CloudWatch prices from the AWS Price List bulk file (publication 2026-12-11), S3 from its bulk file (2026-12-10); the US East run price and the AWS worked example from the CloudWatch pricing page |
| Basis | `synthetics` 0.1.0 (unreleased), defaults: artifacts expire after 31 days, logs kept 30 days, a success alarm per canary |

> **Verify before quoting externally.** These prices were read from Price
> List files and the pricing page while writing this document, not pulled by
> a tool that keeps them current. Lambda's share is derived from AWS's own
> worked example, not priced line by line.

## What is billed

| Line | Unit price | Billed to | Grows with |
|---|---|---|---|
| Canary runs | $0.0015 per run (London); $0.0012 (US East). 100 runs a month free per account | This account | Canaries × frequency × (1 + retries) |
| Lambda, data transfer and the rest of a run | ≈ $0.00053 per run (derived below) | This account | Runs, memory, run length |
| Alarms | $0.10 per alarm a month (standard resolution) | This account | Canaries with an alarm (+1 with a duration alarm) |
| Log ingestion | $0.5985 per GB | This account | Runs × log size |
| Log storage | $0.0315 per GB-month | This account | Bounded by `logs.retention_days` |
| Artifacts in S3 | $0.024 per GB-month (first 50 TB); $0.0053 per 1,000 PUTs | The bucket owner | Bounded by the lifecycle rule (module bucket) or yours |
| KMS requests | Per 10,000 requests, on the key owner's bill | The key owner | Artifacts written under SSE-KMS (the bucket key cuts them) |
| X-Ray traces | Per trace recorded | This account | Only with `active_tracing` |

**The other per-run cost.** AWS's example (US East): 5 canaries every 5
minutes cost $74.66 a month. Their runs are 5 × 8,640 × $0.0012 = $51.84,
so everything else is $22.82 over 43,200 runs ≈ **$0.00053 per run**. A
heavier script (more memory, longer runs) costs more.

## Runs per canary

30 days a month; each retry is another billed run.

| Schedule | Runs a month | London | US East |
|---|---:|---:|---:|
| `rate(1 minute)` | 43,200 | $64.80 | $51.84 |
| `rate(5 minutes)` (default) | 8,640 | $12.96 | $10.37 |
| `rate(15 minutes)` | 2,880 | $4.32 | $3.46 |
| `rate(1 hour)` | 720 | $1.08 | $0.86 |

`output.governance.canaries[*].runs_per_month` gives the count for each canary.

## Three micro-frontend setups (London)

Runs × $0.0015, plus runs × $0.00053, plus alarms × $0.10.

| Setup | Canaries | Runs a month | Runs | Other per run | Alarms | Total a month |
|---|---|---:|---:|---:|---:|---:|
| Small | `mfe` and `heartbeat`, both every 5 minutes | 17,280 | $25.92 | $9.13 | 2 × $0.10 = $0.20 | **$35.25** |
| Medium | `mfe` every minute; `heartbeat` and `api` every 5 minutes; a login `script` every 15 minutes with one retry (5,760 runs counted at worst case) | 66,240 | $99.36 | $34.99 | 5 × $0.10 = $0.50 | **$134.85** |
| Large | `mfe` and `api` every minute from three Regions (6 canaries) | 259,200 | $388.80 | $136.92 | 12 × $0.10 = $1.20 | **$526.92** |

The medium row counts the login canary's retry on every run (2,880 × 2):
the most it can cost. Logs and artifacts add cents to these totals (below).

**The frequency is the bill.** Moving the medium setup's `mfe` canary from
every minute to every 5 minutes removes 34,560 runs: $70.10 a month.

## The growing lines

**Artifacts.** Assume 100 KB per run (report, HAR file, log; generated
scripts take screenshots only on failure). One canary every minute writes
43,200 × 100 KB ≈ 4.12 GB a month.

| Bucket | Stored after 12 months | 24 months | 36 months | Monthly cost at month 36 |
|---|---:|---:|---:|---:|
| Module bucket, 31-day expiry | ≈ 4.26 GB | ≈ 4.26 GB | ≈ 4.26 GB | $0.10 |
| A bucket without expiry | 49.4 GB | 98.9 GB | 148.3 GB | $3.56, and rising |

The PUT requests cost more than the storage: about 4 objects per run is
172,800 PUTs, $0.92 a month per canary every minute, whatever the expiry.

**Logs.** Assume 20 KB per run: one canary every minute ingests ≈ 0.82 GB a
month, $0.49, and keeps ≈ 0.82 GB at 30-day retention, $0.03. With
`logs.managed = false` the groups never expire: storage then grows by
0.82 GB ($0.026) every month for as long as the canary runs.

## What moves the bill, by dollars per hour of work

1. **Schedule.** The dominant line; most pages need a check every 5 minutes,
   not every minute. Minutes of work, tens of dollars a month per canary.
2. **Retries.** Each retry is a billed run; `retries = 1` doubles a failing
   canary's cost, and a canary that fails often should be fixed instead.
3. **Regions.** Each extra Region is another canary; watch from a second
   Region only the paths whose regional failure you would act on.
4. **Artifact expiry and log retention.** Cents today, but the only lines
   without a ceiling when turned off; the defaults bound them.
