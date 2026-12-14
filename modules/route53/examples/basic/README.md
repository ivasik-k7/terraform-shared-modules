# Basic

The smallest useful call: one public zone, `shop.example.com`, with a CNAME
and a TXT record. Query logging is on by default: the module creates
`/aws/route53/shop.example.com` in us-east-1 with 30-day retention and the
resource policy Route 53 needs.

The zone answers nobody until its parent delegates to it:
`parent_zone_requirements["shop"].ns` is the NS record to hand to the parent
zone's owner or the registrar.

One advisory check is acknowledged: the zone is not DNSSEC-signed.
[complete](../complete) shows signing, and query logs under a customer key.
