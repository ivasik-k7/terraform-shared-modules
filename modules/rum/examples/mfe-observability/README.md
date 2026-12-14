# mfe-observability

Real-user monitoring for a micro-frontend site, composed with the sibling
modules:

| Module | Role here |
|---|---|
| `../../../keel-signals` | Severity topics; `topic_arns` goes to RUM's `alarm_topic_arns` unchanged |
| `../..` (rum) | App monitor for the shell's domain, extended metrics for the `/catalog` and `/checkout` micro-frontends, the default alarms plus `min_sessions` |
| `../../../cloudfront` | The distribution; its `content_security_policy` is built from `module.rum.csp_sources` |

RUM takes the domain, not the distribution's outputs, so the distribution can
read RUM's CSP sources without a dependency cycle. With the default npm
delivery `csp_sources` is known at plan; with the CDN or self-hosted loader
its hash is known after the first apply.

The certificate and web ACL are placeholders; in a real root they come from
`modules/acm` and `modules/wafv2` (see `../../../cloudfront/examples/mfe`).
After the apply, run `extended_metric_definitions.command` once.
