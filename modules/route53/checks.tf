# Warnings a reviewer should see; silent under create = false and once acknowledged.

locals {
  ack_hint = "Acknowledge it with acknowledged_checks if this is intended."

  unlogged_public_zones = sort([for k, z in local.public_zones : k if !z.query_logging])
  unsigned_public_zones = sort([for k in keys(local.public_zones) : k if !contains(keys(local.signing_zones), k)])
  force_destroyed_zones = sort([for k, z in local.zones : k if z.force_destroy])
  unalarmed_failures    = !local.alarms_on && (length(local.signing_zones) + length(var.health_checks)) > 0
}

check "public_zones_log_queries" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "public_zones_log_queries") ? true : length(local.unlogged_public_zones) == 0)
    error_message = "Public zones ${join(", ", local.unlogged_public_zones)} do not log queries: there is no record of what was asked of them. ${local.ack_hint}"
  }
}

check "public_zones_are_dnssec_signed" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "public_zones_are_dnssec_signed") ? true : length(local.unsigned_public_zones) == 0)
    error_message = "Public zones ${join(", ", local.unsigned_public_zones)} are not DNSSEC-signed: a validating resolver cannot tell their answers from forged ones. Signing needs a parent that serves DS records. ${local.ack_hint}"
  }
}

check "failures_are_alarmed" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "failures_are_alarmed") ? true : !local.unalarmed_failures)
    error_message = "No alarm_actions: an unhealthy endpoint, or a DNSSEC key needing action (which ends in the zone failing validation everywhere), reaches nobody. ${local.ack_hint}"
  }
}

check "zones_keep_their_records" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "zones_keep_their_records") ? true : length(local.force_destroyed_zones) == 0)
    error_message = "Zones ${join(", ", local.force_destroyed_zones)} have force_destroy: destroying or replacing one deletes every record in it, including those other workspaces wrote. ${local.ack_hint}"
  }
}

check "query_log_retention_is_bounded" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "query_log_retention_is_bounded") ? true : (length(local.logged_zones) == 0 ? true : var.query_logging.retention_days != 0))
    error_message = "query_logging.retention_days = 0 keeps every query log forever in us-east-1, billed every month for everything ever logged. ${local.ack_hint}"
  }
}
