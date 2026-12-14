# cross-account / dns-account

The DNS account's half of [`cross-account`](..): the validation records the
application account's certificates need, written into the zone this account
owns through [`modules/route53`](../../../../route53), found by name in its
`existing_zones`.

`acm_validation_records` is the application workspace's `validation_records`
output, unchanged. The records must stay: ACM re-checks them at every
renewal, and deleting one stops the certificates from renewing.
