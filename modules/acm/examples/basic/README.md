# basic

One certificate for `example.com` and `www.example.com`, for a CloudFront
distribution, validated in this account's public hosted zone.

- `for_cloudfront = true` puts the certificate in us-east-1, while the
  provider's Region stays eu-west-2.
- With `existing_zones` set, the module writes the two validation CNAMEs and
  waits until the certificate is ISSUED: `certificate_arn` is safe to hand to
  the distribution in the same apply.
- The CNAMEs stay in the zone: ACM re-checks them at every renewal.

Input: `zone_id`, the hosted zone ID of `example.com`.
