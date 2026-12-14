locals {
  create = var.create

  # Module keys last, so a caller's tags cannot override them.
  module_tags = {
    "ManagedBy" = "Terraform"
    "Module"    = "synthetics"
  }
  common_tags = merge(var.tags, local.module_tags)

  # Placeholders so ARN expressions still evaluate when create = false.
  partition  = coalesce(one(data.aws_partition.current[*].partition), "aws")
  region     = coalesce(one(data.aws_region.current[*].region), "us-east-1")
  account_id = coalesce(one(data.aws_caller_identity.current[*].account_id), "000000000000")

  acknowledged = toset(var.acknowledged_checks)
  severities   = ["info", "warning", "high", "critical"]

  canaries = local.create ? var.canaries : {}

  canary_names   = { for k in keys(local.canaries) : k => "${var.name}-${k}" }
  canary_regions = { for k, c in local.canaries : k => c.region != "" ? c.region : local.region }
  runtimes       = { for k, c in local.canaries : k => c.runtime_version != "" ? c.runtime_version : var.runtime_version }
  role_names     = { for k in keys(local.canaries) : k => "${var.name}-${k}-canary" }
  role_arns      = { for k in keys(local.canaries) : k => "arn:${local.partition}:iam::${local.account_id}:role/${local.role_names[k]}" }
  in_vpc         = { for k, c in local.canaries : k => length(c.vpc_subnet_ids) > 0 }

  # rate(N minutes) in seconds; 0 for cron and for rate(0 ...), which runs once.
  rate_seconds = { for k, c in local.canaries : k => try(
    tonumber(regex("^rate\\(([0-9]+) (minute|minutes|hour)\\)$", c.schedule)[0]) * (regex("^rate\\(([0-9]+) (minute|minutes|hour)\\)$", c.schedule)[1] == "hour" ? 3600 : 60),
    0,
  ) }
  is_cron = { for k, c in local.canaries : k => startswith(c.schedule, "cron(") }

  # Artifacts: the caller's bucket, or one the module creates.
  create_bucket     = local.create && var.artifacts.bucket_name == ""
  artifact_bucket   = var.artifacts.bucket_name != "" ? var.artifacts.bucket_name : "${var.name}-synthetics-${local.account_id}-${local.region}"
  bucket_region     = var.artifacts.bucket_region != "" ? var.artifacts.bucket_region : local.region
  bucket_arn        = "arn:${local.partition}:s3:::${local.artifact_bucket}"
  artifact_prefixes = { for k in keys(local.canaries) : k => "${var.artifacts.prefix}${local.canary_names[k]}" }
  artifact_expiry   = max(var.artifacts.success_retention_days, var.artifacts.failure_retention_days)

  # Code: the generated kinds and script.file are packaged here; script.s3_* is the caller's zip.
  packaged  = { for k, c in local.canaries : k => c if c.kind != "script" ? true : c.script.file != "" }
  code_file = { for k, c in local.packaged : k => c.kind == "script" ? basename(c.script.file) : "${c.kind}.js" }
  handlers = { for k, c in local.canaries : k => (
    c.kind != "script" ? "${c.kind}.handler" : (
      c.script.handler != "" ? c.script.handler : "${trimsuffix(basename(c.script.file), ".js")}.handler"
    )
  ) }

  # Navigation budget per page: half the run, at most 30 s.
  nav_timeout_ms = { for k, c in local.canaries : k => min(30000, c.timeout_seconds * 500) }

  # JSON per branch: the kinds' configurations are different object types.
  script_config = { for k, c in local.packaged : k => (
    c.kind == "heartbeat" ? jsonencode({
      nav_timeout_ms = local.nav_timeout_ms[k]
      max_load_ms    = c.max_load_ms
      targets        = [for u in c.urls : { step = substr("load ${u}", 0, 120), url = u, statuses = c.expected_statuses }]
      }) : c.kind == "mfe" ? jsonencode({
      nav_timeout_ms = local.nav_timeout_ms[k]
      shell          = { url = c.shell_url, selector = c.shell_selector }
      ignored        = c.ignored_console_errors
      remotes = [for n in sort(keys(c.remote_entries)) : {
        step = "remote ${n}"
        url  = c.remote_entries[n]
        # A module federation manifest is JSON; every other entry is JavaScript.
        content_types = endswith(split("?", c.remote_entries[n])[0], ".json") ? ["application/json"] : ["application/javascript", "text/javascript", "application/x-javascript"]
      }]
      }) : c.kind == "api" ? jsonencode({
      requests = [for n in sort(keys(c.requests)) : {
        step          = n
        url           = c.requests[n].url
        method        = c.requests[n].method
        headers       = c.requests[n].headers
        body          = c.requests[n].body
        statuses      = c.requests[n].expected_statuses
        body_contains = c.requests[n].body_contains
      }]
    }) : ""
  ) }

  code = { for k, c in local.packaged : k => (
    c.kind == "script" ? file(c.script.file) : templatefile("${path.module}/templates/${c.kind}.js.tftpl", { config = local.script_config[k] })
  ) }

  # The provider re-reads zip_file only when its path changes, so the path carries the content hash.
  zip_paths = { for k in keys(local.packaged) : k => "${path.root}/.terraform/synthetics/${local.canary_names[k]}-${local.canary_regions[k]}-${substr(sha256(local.code[k]), 0, 16)}.zip" }

  # Alarms only with topics; a severity without a topic is refused by a precondition.
  alarms_on       = length(var.alarm_topic_arns) > 0
  success_alarms  = local.alarms_on ? { for k, c in local.canaries : k => c if c.alarm_severity != "" } : {}
  duration_alarms = local.alarms_on ? { for k, c in local.canaries : k => c if c.duration_alarm_ms > 0 } : {}
  alarm_periods   = { for k in keys(local.canaries) : k => max(var.alarm_evaluation.period_seconds, local.rate_seconds[k]) }

  # Secret-looking names in configuration that ends up in plain text.
  secret_name_pattern = "(?i)(password|passwd|secret|token|api[_-]?key|authorization|cookie|credential|private[_-]?key)"
  secret_looking = sort(distinct(flatten([for k, c in local.canaries : concat(
    [for e in keys(c.environment) : "${k}: environment.${e}" if can(regex(local.secret_name_pattern, e)) ? !can(regex("(?i)_(arn|id|name)$", e)) : false],
    flatten([for n, r in c.requests : [for h in keys(r.headers) : "${k}: requests.${n}.headers.${h}" if can(regex(local.secret_name_pattern, h))]]),
  )])))
}
