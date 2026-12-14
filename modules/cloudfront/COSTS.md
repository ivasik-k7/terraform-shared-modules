# What a CloudFront distribution costs

| | |
|---|---|
| Regions | Global (CloudFront), us-east-1 (logs, metrics, alarms), eu-west-2 (S3 example) |
| Currency | USD |
| Pricing date | 2026-12-14: AWS Price List API, offers `AmazonCloudFront` (published 2026-10-19), `AmazonCloudWatch` us-east-1 (2026-12-11), `AmazonS3` eu-west-2 (2026-12-10) |
| Basis | cloudfront 0.1.0, defaults: `PriceClass_100`, logs to CloudWatch Logs kept 30 days, no additional metrics, no alarms |

Prices are on-demand list prices. CloudFront's flat-rate plans and private
pricing replace them; this module does not select a plan.

## What is billable

| Line | Unit price | Driven by | Billed to |
|---|---|---|---|
| **Data transfer out** | $0.085 per GB (US, Canada, Europe, first 10 TB a month) to $0.120 (Asia Pacific); the first 1,024 GB a month are $0 | Bytes served to viewers; `price_class`; `compress` | This account |
| **HTTPS requests** | $0.0100 per 10,000 (US, Canada), $0.0120 (Europe, Asia, India, Middle East, Africa), $0.0125 (Australia), $0.0220 (South America); the first 10,000,000 a month are $0 | Every viewer request | This account |
| CloudFront Functions | $0.10 per million invocations; the first 2,000,000 a month are $0 | Every request to a behavior with `spa_index` or `release_key` | This account |
| KeyValueStore reads | $0.03 per million; the first 2,000,000 a month are $0 | Index and entry point requests under release routing | This account |
| KeyValueStore API calls | $0.001 per call | Each release: `describe-key-value-store` and `update-keys` | This account (the pipeline's) |
| **Access logs, CloudWatch Logs** | $0.50 per GB ingested (first 10 TB a month), $0.03 per GB-month stored | `logging.destination = "cloudwatch"`, request volume, `retention_days` | This account, us-east-1 |
| Access logs, S3 | $0 for delivery (Parquet conversion $0.03 per GB); storage at the bucket's price, $0.024 per GB-month in eu-west-2 | `logging.destination = "s3"`; the bucket's lifecycle | The log bucket's owner |
| Origin Shield | $0.0075 per 10,000 requests (US Regions), $0.009 (Europe, Asia Pacific), $0.016 (São Paulo) | Requests that miss the edge cache, per origin with `origin_shield_region` | This account |
| Data transfer to origin | $0.02 per GB (US, Canada, Europe) to $0.16 (India) | Request bodies: PUT, POST to an API origin | This account |
| Additional metrics | $0.30 per metric-month, up to 8 per distribution: at most $2.40 | `additional_metrics` | This account |
| Alarms | $0.10 per alarm-month | `alarms`: up to 3 | This account |
| Invalidations | First 1,000 paths a month $0, then $0.005 per path | The pipelines' `create-invalidation` calls; release routing needs none | This account |
| Origin access control, policies, the function and the store | No price-list line | | |

### By edge region (what `price_class` chooses between)

Per the price list's regions; which countries each price class includes is on
the CloudFront pricing page.

| Edge region | Data out, first 10 TB, per GB | HTTPS requests per 10,000 | To origin per GB |
|---|---|---|---|
| United States | $0.085 | $0.0100 | $0.020 |
| Canada | $0.085 | $0.0100 | $0.020 |
| Europe | $0.085 | $0.0120 | $0.020 |
| India | $0.109 | $0.0120 | $0.160 |
| South America | $0.110 | $0.0220 | $0.125 |
| Middle East | $0.110 | $0.0120 | $0.060 |
| South Africa | $0.110 | $0.0120 | $0.060 |
| Japan | $0.114 | $0.0120 | $0.060 |
| Australia | $0.114 | $0.0125 | $0.080 |
| Asia Pacific | $0.120 | $0.0120 | $0.060 |

## A month for one micro-frontend site

50 million requests (80% Europe, 20% United States, all HTTPS), 2,048 GB
served, every request through the router, 10% of them index or entry point
reads from the store, 100 releases, and an assumed 0.8 KB of log per request
(40 GB of logs; measure yours from the log group's `IncomingBytes`).

| Line | Arithmetic | Month |
|---|---|---|
| Data out | (2,048 − 1,024 free) GB × $0.085 | $87.04 |
| Requests | (50 M − 10 M free) = 40 M: 32 M × $0.0000012 + 8 M × $0.000001 | $46.40 |
| Router | (50 M − 2 M free) × $0.0000001 | $4.80 |
| Store reads | (5 M − 2 M free) × $0.00000003 | $0.09 |
| Store API | 100 releases × 2 calls × $0.001 | $0.20 |
| Log ingestion | 40 GB × $0.50 | $20.00 |
| Log storage | about one month kept: 40 GB × $0.03 | $1.20 |
| **Total, defaults** | | **$159.73** |
| With `additional_metrics` and three alarms | + $2.40 + 3 × $0.10 | $162.43 |
| With Origin Shield in London on a 90% hit rate | + 5 M × $0.0000009 | + $4.50 |
| Logs to S3 instead of CloudWatch | − $21.20, + 40 GB × $0.024 a month stored, to the bucket owner | $138.53 + $0.96 |

## The line that grows

**Access logs kept forever.** Ingestion is paid once; storage every month for
everything ever logged. At 40 GB of logs a month:

| Month | Stored | CloudWatch Logs, `retention_days = 0`, that month | S3 without a lifecycle rule, that month |
|---|---|---|---|
| 1 | 40 GB | $1.20 | $0.96 |
| 12 | 480 GB | $14.40 | $11.52 |
| 36 | 1,440 GB | $43.20 | $34.56 |
| 60 | 2,400 GB | $72.00 | $57.60 |

It never levels off. With the default 30 days it stays at about one month of
volume, $1.20 a month here; `log_retention_is_bounded` warns on 0. For S3
the log bucket's lifecycle rule is the bound; this module cannot set it.

**Old release folders.** Release routing never deletes a version's folder,
so every release stays in the origin bucket. Three micro-frontends releasing
20 times a month at 5 MB each add 300 MB a month: 10.8 GB after three years,
$0.26 a month in eu-west-2. Small, but unbounded: expire old version folders
with a lifecycle rule on the prefixes, or let the pipeline delete versions
older than the last few it may roll back to.

## What moves the bill

Ordered by dollars saved per hour of work.

1. **Compression on** (the default): JavaScript, CSS and JSON are served
   gzip or Brotli encoded, and data out is the largest line.
2. **Long edge TTLs on hashed assets** (`immutable`, or `origin_controlled`
   with `max-age=31536000` on the objects): fewer origin fetches, fewer
   Origin Shield requests, faster pages.
3. **`PriceClass_100`** (the default) when viewers are in North America and
   Europe: other regions cost up to 41% more per GB.
4. **Logs to S3** for high-traffic distributions: delivery is free and S3
   storage cheaper than CloudWatch Logs ingestion, at the cost of querying with
   Athena rather than Logs Insights; or `record_fields` to log fewer fields.
5. **Release routing instead of invalidations** once a site releases more than
   1,000 paths a month.
