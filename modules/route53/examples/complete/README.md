# Complete

Every input of the module:

| Part | Shows |
|---|---|
| `zones.root`, `zones.shop` | A signed public zone and a signed subzone; `parent = "root"` makes the module write the subzone's NS and DS records into `example.com`. `shop` carries a second, inactive KSK, the first step of a key rotation |
| `zones.internal` | A private zone created with one VPC, associated with a second in another Region, and authorized for a VPC of another account (`vpc_association_requirements` is what that account runs) |
| `existing_zones`, `zone_id` | Records into zones another workspace owns: by name (`api.example.net`), and the fallback for a name no zone matches |
| `records` | Alias to a load balancer, weighted, failover with health checks, latency, geolocation with a default, geoproximity, multivalue, an apex CAA and a relative name in a private zone |
| `acm_validation_records` | modules/acm's `validation_records`, written into the public zone each domain falls in |
| `health_checks` | HTTPS, string match, fast TCP, CloudWatch metric, and a calculated check over two of them |
| `query_logging`, `alarm_actions` | 90-day query logs under a customer key; alarms on every health check and on DNSSEC failures |

The KMS keys, the topic and the load balancer are placeholders. The keys'
policies must allow what `kms_key_policy_requirements` lists before the
apply, or the KSKs and log groups fail to create.

Where it fails in real use: the parent of `example.com` (the registrar) must
publish the DS record from `parent_zone_requirements` only after the first
apply has turned signing on, and the `payments` VPC is not associated until
its account runs the command in `vpc_association_requirements`.
