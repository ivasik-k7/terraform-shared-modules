# What CloudWatch RUM costs

| | |
|---|---|
| Region | US East (N. Virginia) prices; London and other Regions not compared |
| Currency | USD |
| Pricing date | 2026-12-14 |
| Basis | rum 0.1.0, defaults (`session_sample_rate = 0.1`, errors + performance + http, three alarms) |

> **Prices not pulled from the Price List API in a way that covers every
> Region; verify before quoting externally.** The unit prices below are the
> us-east-1 CloudWatch price list entries read on the pricing date
> (`CW:RUM-events`, `CW:AlarmMonitorUsage`, `DataProcessing-Bytes`,
> `TimedStorage-ByteHrs`). London may differ.

## What is billable

| Line | Unit price | Who is billed | Driven by |
|---|---|---|---|
| RUM events | $1 per 100,000 ($0.00001 each); new RUM customers get 1 million free events once | this account | sessions x `session_sample_rate` x events per session |
| Alarms | $0.10 per alarm metric per month; an error-rate alarm reads two metrics ($0.20), a latency or session alarm one ($0.10) | this account | `alarm_topic_arns`, `alarms` |
| Event copies in CloudWatch Logs (`cw_log_enabled`) | $0.50 per GB ingested (Standard class, the custom-log price; not confirmed for RUM's copies), $0.03 per GB-month stored | this account | events x about 1 KB |
| Identity pool, guest role | $0 (identity pools are free) | | `authorization.mode = cognito` |
| Extended metrics of RUM's default metrics | $0 from RUM | | `extended_metrics` |
| X-Ray traces (`enable_xray`) | X-Ray's price per trace recorded and retrieved; not computed here | this account | sampled sessions' HTTP calls |
| Calls to the RUM data plane and Cognito | Not billed to the site's network: browsers call AWS directly | | |

## Events per session

The web client sends one event per page view, per navigation timing, per web
vital (LCP, CLS, INP), per downloaded resource (`performance`), per error
(`errors`) and per failed call (`http`), and stops at 200 events a session by
default (`sessionEventLimit`). The tables use **100 events per sampled
session** (10 page views with a handful of resources each) and show the
ceiling at 200.

## Three sites, a month

Arithmetic: sessions x rate = sampled sessions; x 100 events = events;
events / 100,000 x $1 = RUM cost. Alarms: defaults $0.20 + $0.20 + $0.10 =
$0.50; all six $0.80.

| Site | Sessions | Rate | Sampled | Events | RUM | Ceiling (200/session) | Alarms | Total |
|---|---|---|---|---|---|---|---|---|
| Small | 50,000 | 0.1 | 5,000 | 500,000 | $5.00 | $10.00 | $0.50 | $5.50 |
| Medium | 1,000,000 | 0.1 | 100,000 | 10,000,000 | $100.00 | $200.00 | $0.50 | $100.50 |
| Large | 10,000,000 | 0.1 | 1,000,000 | 100,000,000 | $1,000.00 | $2,000.00 | $0.80 | $1,000.80 |
| Large, every session (quota raised to about 390 events/s first) | 10,000,000 | 1.0 | 10,000,000 | 1,000,000,000 | $10,000.00 | $20,000.00 | $0.80 | $10,000.80 |

The large site at 0.1 averages 100,000,000 / 2,592,000 s = about 39 events a
second, under the default quota of 50, but its peaks will not be: raise the
quota before relying on the large rows.

With `cw_log_enabled`, add the copies: medium, 10,000,000 events x 1 KB =
about 10 GB, so 10 x $0.50 = $5.00 ingestion and, at 30 days' retention,
about 10 x $0.03 = $0.30 a month stored.

## The line that grows

**Events, with traffic and the sample rate.** RUM keeps events 30 days and
deletes them, so storage does not accumulate; the bill follows traffic month
by month, and a site that grows tenfold pays tenfold. It is bounded by:

| Bound | Effect |
|---|---|
| `session_sample_rate = 0.1` (default) | One session in ten; 1.0 costs ten times as much for little extra precision on a busy site |
| `sessionEventLimit` (web client, default 200) | Caps a runaway page at 200 events a session |
| The account's 50 events/second quota | Caps ingestion at about 130 million events a month (50 x 2,592,000 s), about $1,300; events beyond it are not ingested |
| Telemetries | Dropping `performance` removes resource events, usually the most numerous |

**Event copies** (`cw_log_enabled`) grow only with retention: RUM creates
the group with 30 days, so they plateau at one month of events unless someone
raises it.

**Abuse.** The guest credentials let anyone send events to this app monitor.
Fake events are billed like real ones, up to the account quota above.

## Recommendations, by dollars saved per hour of work

1. Keep `session_sample_rate` at 0.1 or lower on sites above a million
   sessions a month: on the large site, 1.0 costs $9,000 a month more.
2. Leave `cw_log_enabled` off unless an audit needs events beyond 30 days.
3. Drop `performance` where web vitals are already measured elsewhere.
