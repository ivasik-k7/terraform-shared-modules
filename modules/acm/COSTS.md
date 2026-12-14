# What ACM certificates cost

| | |
|---|---|
| Region | Any (ACM prices are not per Region); Route 53 prices are global |
| Currency | USD |
| Pricing date | 2026-12-14 |
| Basis | 0.1.0, any configuration |

> **Verify before quoting externally.** Prices read from the public
> [ACM pricing](https://aws.amazon.com/certificate-manager/pricing/) and
> [AWS Private CA pricing](https://aws.amazon.com/private-ca/pricing/) pages on
> the pricing date, not pulled from the AWS Price List API.

## What is billable

| Line | Unit price | Who is billed | Driven by |
|---|---|---|---|
| Public certificate, used with an integrated service | $0 | | `certificates` |
| Public certificate, `exportable = true` | $0 for the certificate; export-certificate API calls: first 10,000 a month free, then $0.50 per 10,000 | this account | how often someone exports |
| Private certificate (`certificate_authority_arn`), used with an integrated service | $0 | | |
| Private certificate, exported | the CA's per-certificate price at the first export of each key: $0.75 each for the first 1,000 a month in a Region (general-purpose CA), less beyond | this account | exports; a renewal brings a new key, so its first export is charged again |
| The private CA itself | $400 a month (general-purpose), $50 (short-lived certificate mode) | the CA's owner | not this module: it only references the CA |
| Validation CNAMEs | not priced here: one record per domain, in a zone that exists anyway | the zone's owner | `existing_zones`, or the DNS account |

## The line that grows

**None from this module.** Public certificates are free however many there
are and however often they renew; the validation records are one per
domain and do not accumulate (a wildcard shares its apex's record, a name in
two certificates shares one). What can grow is outside it:

| Line | Grows with | Bound |
|---|---|---|
| Exports of private certificates | One charge per certificate per renewal, at its first export: 100 certificates renewed twice a year and exported each time is 100 × 2 × $0.75 = $150 a year | Export only where a workload outside ACM's integrated services needs the key |
| A general-purpose private CA kept for a few certificates | $400 × 12 = $4,800 a year, whatever it issues | Owned by the CA's account; a short-lived or service-affiliated CA where it fits |

## Certificates in the quota, not the bill

ACM counts certificates per account and Region: 2,500 at a time and 5,000
requested in 365 days, expired and replaced ones included
([quotas](https://docs.aws.amazon.com/acm/latest/userguide/acm-limits.html)).
Every replacement (a changed name, key algorithm or `exportable`) is one more
request. Free, but a fleet that churns certificates can hit the yearly quota.
