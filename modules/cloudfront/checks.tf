# Warnings, not refusals: postures a real configuration may want but a reviewer should
# see in every plan. Each is silent under create = false and once acknowledged.

locals {
  ack_hint = "Acknowledge it with acknowledged_checks if this is intended."
}

check "web_acl_is_attached" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "web_acl_is_attached") ? true : var.web_acl_arn != "")
    error_message = "No AWS WAF web ACL: every request from the internet reaches the cache and the origins unfiltered, with no rate limit. Set web_acl_arn (modules/wafv2). ${local.ack_hint}"
  }
}

check "access_logging_is_on" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "access_logging_is_on") ? true : var.logging.destination != "none")
    error_message = "logging.destination = none: no record of who requested what, which an incident or audit will ask for. ${local.ack_hint}"
  }
}

check "log_retention_is_bounded" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "log_retention_is_bounded") ? true : (var.logging.destination == "cloudwatch" ? var.logging.retention_days != 0 : true))
    error_message = "logging.retention_days = 0 keeps every access log line forever; storage is billed every month for everything ever logged. ${local.ack_hint}"
  }
}

check "default_behavior_sets_security_headers" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "default_behavior_sets_security_headers") ? true : try(var.behaviors[local.default_key].response_headers_policy != "", true))
    error_message = "The default behavior has no response headers policy: pages go out without HSTS, nosniff, frame options or a CSP unless the origin adds them. ${local.ack_hint}"
  }
}

check "viewer_tls_floor_is_enforced" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "viewer_tls_floor_is_enforced") ? true : var.certificate_arn != "")
    error_message = "No certificate_arn: with the *.cloudfront.net certificate CloudFront uses the TLSv1 security policy, so viewers can connect with TLS 1.0. Use a custom domain and certificate to enforce TLS 1.2. ${local.ack_hint}"
  }
}

check "viewers_use_https" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "viewers_use_https") ? true : alltrue([for b in values(var.behaviors) : b.viewer_protocol_policy != "allow-all"]))
    error_message = "Behaviors ${join(", ", [for k, b in var.behaviors : k if b.viewer_protocol_policy == "allow-all"])} serve plain HTTP (viewer_protocol_policy = allow-all). ${local.ack_hint}"
  }
}

check "custom_origins_use_https" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "custom_origins_use_https") ? true : alltrue([for o in values(var.origins) : o.type == "custom" ? o.protocol_policy == "https-only" : true]))
    error_message = "Origins ${join(", ", [for k, o in var.origins : k if o.type == "custom" ? o.protocol_policy != "https-only" : false])} can be reached over plain HTTP, so traffic and any origin_custom_headers secret cross the internet unencrypted. ${local.ack_hint}"
  }
}
