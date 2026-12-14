# What Route 53 zones cost

| | |
|---|---|
| Region | Route 53 is global; query logs and alarms are billed in us-east-1 |
| Currency | USD |
| Pricing date | 2026-12-14 |
| Basis | 0.1.0, defaults (query logging on, 30-day retention, no alarms) |

> **Prices not pulled; verify before quoting externally.** Route 53 prices
> are from the public [Route 53 pricing](https://aws.amazon.com/route53/pricing/)
> page; CloudWatch prices from the public AWS price list file for us-east-1
> (publication 2026-12-11), both read on the pricing date. The size of a
> query log entry is an estimate, not a measurement.

## What is billable

| Line | Unit price | Who is billed | Driven by |
|---|---|---|---|
| Hosted zone | $0.50 per zone per month for the first 25 zones of the account, $0.10 after; not prorated; a zone deleted within 12 hours is free | this account | `zones` |
| Records | 10,000 per zone included; $0.0015 per record-month beyond | this account | `records` |
| Queries to a public zone | $0.40 per million (standard, failover, weighted, multivalue); latency $0.60; geolocation and geoproximity $0.70; IP-based $0.80 (first billion a month; half that after) | this account | traffic and TTLs |
| Queries to a private zone | $0 | | |
| Alias queries to CloudFront, ELB, API Gateway, S3 website, VPC endpoints and the other listed services | $0 | | `records` with `alias` |
| Health check, AWS endpoint | $0.50 per month; +$1.00 per optional feature (HTTPS, string match, 10-second interval, latency measurement); calculated and metric checks count as AWS endpoints; 50 AWS-endpoint checks per account free | this account | `health_checks` |
| Health check, other endpoint | $0.75 per month; +$2.00 per optional feature | this account | `health_checks` |
| Query log ingestion | $0.50 per GB (CloudWatch Logs Standard, us-east-1); Route 53 itself charges nothing for logging | this account | queries reaching Route 53 |
| Query log storage | $0.03 per GB-month (us-east-1) | this account | `query_logging.retention_days` |
| Alarms | $0.10 per alarm per month (us-east-1): one per health check, two per signing zone | this account | `alarm_actions` |
| DNSSEC KMS key | $1 per key per month; signing requests $0.15 per 10,000 asymmetric requests (eu-west-2 price list; us-east-1 not checked) | the key's owner | `key_signing_keys` |
| Query log KMS key | $1 per key per month, plus $0.03 per 10,000 requests | the key's owner | `query_logging.kms_key_arn` |

## The line that grows

**Query log storage.** Everything else is a fixed count of zones, checks and
alarms, or tracks traffic month by month. Stored logs accumulate: with
`retention_days = 0` every month adds to every later month's bill.

Assumptions: 150 bytes per logged query (a log line is about 100 characters,
[format](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/query-logs.html)),
stored uncompressed (an upper bound), for a zone whose resolvers send Route 53
10 million queries a month (resolvers answer from cache until the TTL
expires, so this is far below end-user lookups).

| | Per month |
|---|---|
| Logged volume | 10,000,000 × 150 B = 1.5 GB |
| Ingestion | 1.5 GB × $0.50 = $0.75 |
| Queries themselves | 10 × $0.40 = $4.00 |

Storage, by retention:

| Retention | Stored at steady state | Storage per month | After 12 months | After 36 months |
|---|---|---|---|---|
| 30 days (default) | 1.5 GB | $0.045 | $0.045 | $0.045 |
| 365 days | 18 GB | $0.54 | $0.54 | $0.54 |
| 0 (forever) | 1.5 GB × months elapsed | grows $0.045 a month | 18 GB: $0.54 | 54 GB: $1.62 |

Over three years, forever costs 1.5 × (1 + 2 + … + 36) = 999 GB-months ×
$0.03 = $29.97 in storage against 36 × $0.045 = $1.62 at 30 days, per zone at
this traffic; it scales linearly with traffic. Ingestion ($0.75 a month here)
is the same at any retention, so at modest traffic the query bill dominates
and logging adds about a fifth; at a busy zone with long retention, storage
overtakes ingestion after 17 months (0.75 / 0.045).

## Example: the complete example, a month

| Line | Quantity | Cost |
|---|---|---|
| Zones | 3 (`root`, `shop`, `internal`) | 3 × $0.50 = $1.50 |
| Health checks | `origin_primary` HTTPS ($0.75 + $2.00, other endpoint), `origin_secondary` HTTPS string match ($0.75 + 2 × $2.00), `smtp` TCP 10 s ($0.75 + $2.00), `queue_depth` metric ($0.50), `origins` calculated ($0.50) | $2.75 + $4.75 + $2.75 + $0.50 + $0.50 = $11.25 |
| Alarms | 5 health checks + 2 signing zones × 2 | 9 × $0.10 = $0.90 |
| Fixed total | | $13.65 |
| Plus | queries, query logs (above), the three KMS keys (key owner, 3 × $1) | |

The health checks are priced as non-AWS endpoints; if they are AWS
endpoints within the free 50, they cost nothing.

## Recommendations, by dollars per hour of work

1. Keep the default retention, or set the one your audit policy requires;
   never 0 without an export to S3 (lifecycle there is cheaper storage).
2. Point apex and `www` at CloudFront or load balancers with alias records:
   those queries are free; a CNAME to the same target is billed.
3. Raise TTLs where records rarely change: fewer queries reach Route 53,
   and fewer are logged. Keep them low on records you fail over.
4. Use HTTP rather than HTTPS health checks against endpoints that answer
   both, and the 30-second interval: each optional feature is $1-2 a month
   per check.
