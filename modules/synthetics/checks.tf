# Warnings, not refusals: postures a real configuration may want, but a reviewer
# should see. Each is silent under create = false and once acknowledged.

locals {
  ack_hint = "Acknowledge it with acknowledged_checks if this is intended."

  unalarmed   = sort([for k, c in local.canaries : k if !local.alarms_on ? true : c.alarm_severity == ""])
  plain_http  = sort([for k, c in local.canaries : k if anytrue([for u in concat(c.urls, [c.shell_url], values(c.remote_entries), [for r in values(c.requests) : r.url]) : startswith(u, "http://")])])
  unversioned = sort([for k, c in local.canaries : k if c.kind == "script" ? (c.script.s3_bucket != "" ? c.script.s3_version == "" : false) : false])
  stopped     = sort([for k, c in local.canaries : k if !c.start])
}

check "failures_reach_someone" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "failures_reach_someone") ? true : length(local.unalarmed) == 0)
    error_message = "Canaries ${join(", ", local.unalarmed)} have no alarm (alarm_topic_arns is empty, or alarm_severity is \"\"): a failing check is visible only to someone looking at the console. ${local.ack_hint}"
  }
}

check "artifacts_use_a_customer_key" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "artifacts_use_a_customer_key") ? true : var.artifacts.kms_key_arn != "")
    error_message = "Run artifacts (screenshots, HAR files with URLs and response details) are encrypted with SSE-S3, not a key you control: access cannot be revoked by key policy. Set artifacts.kms_key_arn. ${local.ack_hint}"
  }
}

check "log_retention_is_bounded" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "log_retention_is_bounded") ? true : var.logs.managed)
    error_message = "logs.managed = false: Lambda creates each canary's log group on the first run with no retention, so every log line is kept, and billed, forever. ${local.ack_hint}"
  }
}

check "no_secrets_in_canary_config" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "no_secrets_in_canary_config") ? true : length(local.secret_looking) == 0)
    error_message = "${join(", ", local.secret_looking)} look like secrets. Environment variables and generated scripts are stored in plain text in state, in the canary's configuration and in the code zip. Read secrets from Secrets Manager in a script canary (secret_arns). ${local.ack_hint}"
  }
}

check "targets_use_https" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "targets_use_https") ? true : length(local.plain_http) == 0)
    error_message = "Canaries ${join(", ", local.plain_http)} call http:// URLs: requests and their reports travel unencrypted. AWS recommends https:// only. ${local.ack_hint}"
  }
}

check "script_code_is_versioned" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "script_code_is_versioned") ? true : length(local.unversioned) == 0)
    error_message = "Canaries ${join(", ", local.unversioned)} take code from S3 without s3_version: a new upload under the same key is never deployed, because nothing in the plan changes. Set script.s3_version (or a new key per build). ${local.ack_hint}"
  }
}

check "canaries_are_started" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "canaries_are_started") ? true : length(local.stopped) == 0)
    error_message = "Canaries ${join(", ", local.stopped)} are created stopped (start = false): they check nothing until someone starts them. ${local.ack_hint}"
  }
}
