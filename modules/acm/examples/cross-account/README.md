# cross-account

The zone for `shop.example.com` is in a DNS account; the certificates are in
the application account. Two workspaces, one per account:

| Directory | Workspace | Does |
|---|---|---|
| this one | application account | Requests a CloudFront certificate (wildcard and apex) and a regional one. No `existing_zones`, so nothing is written to DNS and nothing waits |
| [`dns-account`](dns-account) | DNS account | Writes `validation_records` into the zone through [`modules/route53`](../../../route53)'s `acm_validation_records` |

Order in HCP Terraform:

1. Apply this workspace. The certificates are `PENDING_VALIDATION`; the
   records' contents are now known in `validation_records`.
2. The DNS workspace reads them (`tfe_outputs`, or a run trigger from this
   workspace) and applies. ACM issues the certificates within minutes.
3. Only then apply whatever uses `certificates.<key>.arn`: CloudFront and load
   balancers refuse a certificate that is not ISSUED.

ACM gives up on a certificate it cannot validate within 72 hours: request it
again (a new plan replaces it). The records must stay in the zone, or the
certificates stop renewing.
