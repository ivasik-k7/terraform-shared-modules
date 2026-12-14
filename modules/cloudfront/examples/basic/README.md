# basic

The smallest useful call: a single-page app served from one S3 bucket on the
distribution's `*.cloudfront.net` domain.

- The bucket stays private. The module creates an origin access control and
  emits the bucket policy statement in `origin_bucket_policy_requirements`;
  with `modules/s3`, pass the distribution ARN in `cloudfront_distribution_arns`
  instead.
- `spa_index = "index.html"` sends client-side routes (`/orders/42`) to the
  app's `index.html`; a missing asset (`/assets/app.123.js`) still fails as
  403 instead of returning HTML.
- Access logs go to a log group in us-east-1 kept 30 days.

Two advisory checks are acknowledged on purpose: there is no WAF
(`web_acl_is_attached`), and without a custom certificate CloudFront uses the
TLSv1 security policy (`viewer_tls_floor_is_enforced`). See
[examples/complete](../complete) for a custom domain, WAF and TLS 1.2.
