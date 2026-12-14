variable "create" {
  description = "Create the resources. false plans nothing and leaves every output null."
  type        = bool
  default     = true
  nullable    = false
}

variable "name" {
  description = "Prefix of every name: canaries are <name>-<key>, roles <name>-<key>-canary, the artifact bucket <name>-synthetics-<account>-<region>, the group <name>. Lowercase letters, digits and hyphens, at most 24. Changing it replaces everything."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,22}[a-z0-9]$", var.name))
    error_message = "name must be 2-24 lowercase letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "canaries" {
  description = <<-EOT
    Canaries keyed by a short name (static: it is the resource address and part of the canary name). Each run is billed ($0.0012 per run in US East (N. Virginia), $0.0015 in London; rate(5 minutes) is 8,640 runs, about $10-13 a month per canary, plus Lambda, logs and S3).
    kind:
    - heartbeat: loads each of urls in a headless browser; fails on a status outside expected_statuses or a load slower than max_load_ms (0: no limit).
    - mfe: loads shell_url, waits for shell_selector, fails on console errors (except ignored_console_errors, regular expressions) or a failed request, then fetches every remote_entries URL (name => URL of remoteEntry.js or mf-manifest.json) and fails unless it answers 200 with a JavaScript (or, for .json, JSON) content type.
    - api: sends each of requests (name => { url, method, headers, body, expected_statuses, body_contains }) and fails on another status or a body without body_contains.
    - script: your own code. script.file is a single CommonJS .js file the module packages (Puppeteer runtimes only); script.s3_bucket/s3_key/s3_version point at a zip you built for any runtime. handler defaults to <file name>.handler.
    The generated kinds use syn-nodejs-puppeteer 13.1 or later (the @aws/synthetics-* namespace). Generated scripts carry their configuration, so nothing secret belongs in urls, headers or bodies: a script that needs a secret reads it from Secrets Manager (secret_arns grants the read).
    Common: schedule (rate(N minutes) from 1 to 60, rate(1 hour), rate(0 minutes) for once, or cron(...)), runtime_version (empty: var.runtime_version), timeout_seconds (15-840, at most the rate), memory_mb (0: AWS's default; else 960-3008 in steps of 64; Lambda bills by memory), retries (0-2 retries of a failed run, each billed as a run), active_tracing (X-Ray, billed per trace), environment (non-secret; visible to anyone who can read the canary), secret_arns, region (empty: the provider's Region), vpc_subnet_ids and vpc_security_group_ids (both or neither), start, alarm_severity (a key of alarm_topic_arns; empty: no alarm), alarm_success_percent (alarm while the average SuccessPercent is below it), duration_alarm_ms (0: none) and duration_alarm_severity, tags.
  EOT
  type = map(object({
    kind = string

    urls              = optional(list(string), [])
    expected_statuses = optional(list(number), [200])
    max_load_ms       = optional(number, 0)

    shell_url              = optional(string, "")
    shell_selector         = optional(string, "")
    remote_entries         = optional(map(string), {})
    ignored_console_errors = optional(list(string), [])

    requests = optional(map(object({
      url               = string
      method            = optional(string, "GET")
      headers           = optional(map(string), {})
      body              = optional(string, "")
      expected_statuses = optional(list(number), [200])
      body_contains     = optional(string, "")
    })), {})

    script = optional(object({
      file       = optional(string, "")
      handler    = optional(string, "")
      s3_bucket  = optional(string, "")
      s3_key     = optional(string, "")
      s3_version = optional(string, "")
    }), {})

    schedule               = optional(string, "rate(5 minutes)")
    runtime_version        = optional(string, "")
    timeout_seconds        = optional(number, 60)
    memory_mb              = optional(number, 0)
    retries                = optional(number, 0)
    active_tracing         = optional(bool, false)
    environment            = optional(map(string), {})
    secret_arns            = optional(list(string), [])
    region                 = optional(string, "")
    vpc_subnet_ids         = optional(list(string), [])
    vpc_security_group_ids = optional(list(string), [])
    start                  = optional(bool, true)

    alarm_severity          = optional(string, "high")
    alarm_success_percent   = optional(number, 90)
    duration_alarm_ms       = optional(number, 0)
    duration_alarm_severity = optional(string, "warning")

    tags = optional(map(string), {})
  }))
  nullable = false

  validation {
    condition     = length(var.canaries) > 0 && alltrue([for k in keys(var.canaries) : can(regex("^[a-z0-9]([a-z0-9-]{0,22}[a-z0-9])?$", k))])
    error_message = "canaries needs at least one entry; keys are 1-24 lowercase letters, digits and hyphens, not starting or ending with a hyphen."
  }

  validation {
    condition     = alltrue([for c in values(var.canaries) : contains(["heartbeat", "mfe", "api", "script"], c.kind)])
    error_message = "kind must be heartbeat, mfe, api or script."
  }

  validation {
    # Each kind reads only its own fields; anything else set would be silently ignored.
    condition = alltrue([for c in values(var.canaries) : alltrue([
      c.kind == "heartbeat" ? length(c.urls) > 0 : length(c.urls) == 0 && c.max_load_ms == 0,
      c.kind == "mfe" ? c.shell_url != "" : c.shell_url == "" && c.shell_selector == "" && length(c.remote_entries) == 0 && length(c.ignored_console_errors) == 0,
      c.kind == "api" ? length(c.requests) > 0 : length(c.requests) == 0,
      c.kind == "script" ? (c.script.file != "") != (c.script.s3_bucket != "") : c.script.file == "" && c.script.s3_bucket == "" && c.script.handler == "",
    ])])
    error_message = "Each kind needs its own fields and no others: heartbeat urls (and max_load_ms); mfe shell_url (and shell_selector, remote_entries, ignored_console_errors); api requests; script exactly one of script.file or script.s3_bucket."
  }

  validation {
    condition = alltrue(flatten([for c in values(var.canaries) : [
      for u in concat(c.urls, c.shell_url == "" ? [] : [c.shell_url], values(c.remote_entries), [for r in values(c.requests) : r.url]) :
      can(regex("^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^\\s]*)?$", u))
    ]]))
    error_message = "Every URL (urls, shell_url, remote_entries, requests.url) must be an absolute http:// or https:// URL without spaces."
  }

  validation {
    condition = alltrue(flatten([for c in values(var.canaries) : concat(
      [for s in c.expected_statuses : s >= 100 && s <= 599 && floor(s) == s],
      [for r in values(c.requests) : alltrue([for s in r.expected_statuses : s >= 100 && s <= 599 && floor(s) == s])],
      [for r in values(c.requests) : length(r.expected_statuses) > 0 && contains(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"], r.method)],
      [length(c.expected_statuses) > 0, c.max_load_ms >= 0],
    )]))
    error_message = "expected_statuses must be non-empty lists of HTTP status codes (100-599); method one of GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS; max_load_ms 0 or more."
  }

  validation {
    condition = alltrue(flatten([for c in values(var.canaries) : concat(
      [for k in keys(c.remote_entries) : can(regex("^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$", k))],
      [for k in keys(c.requests) : can(regex("^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$", k))],
      [for p in c.ignored_console_errors : can(regexall(p, ""))],
    )]))
    error_message = "remote_entries and requests keys name steps (and their metrics): 1-64 letters, digits, spaces, dots, underscores and hyphens. ignored_console_errors must be regular expressions."
  }

  validation {
    condition = alltrue([for c in values(var.canaries) : c.kind != "script" ? true : alltrue([
      c.script.file == "" ? true : endswith(c.script.file, ".js"),
      c.script.s3_bucket == "" ? true : c.script.s3_key != "" && c.script.handler != "",
      c.script.handler == "" ? true : can(regex("^[A-Za-z0-9_./-]+\\.[A-Za-z_$][A-Za-z0-9_$]*$", c.script.handler)),
    ])])
    error_message = "script.file must be a .js file; script.s3_bucket needs s3_key and handler; handler is <file path without .js>.<function>."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonSynthetics/latest/APIReference/API_CanaryScheduleInput.html
    condition = alltrue([for c in values(var.canaries) : anytrue([
      can(regex("^rate\\((0 (minute|minutes|hour)|1 minute|([2-9]|[1-5][0-9]|60) minutes|1 hour)\\)$", c.schedule)),
      can(regex("^cron\\([^()]+\\)$", c.schedule)),
    ])])
    error_message = "schedule must be rate(1 minute), rate(N minutes) with N from 2 to 60, rate(1 hour), rate(0 minutes) to run once, or cron(...)."
  }

  validation {
    # Lambda cold start and instrumentation need 15 s; the API refuses a timeout longer than the rate.
    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries_Create.html
    condition = alltrue([for c in values(var.canaries) : alltrue([
      c.timeout_seconds >= 15 && c.timeout_seconds <= 840 && floor(c.timeout_seconds) == c.timeout_seconds,
      try(tonumber(regex("^rate\\(([0-9]+) minutes?\\)$", c.schedule)[0]) == 0 ? true : c.timeout_seconds <= tonumber(regex("^rate\\(([0-9]+) minutes?\\)$", c.schedule)[0]) * 60, true),
    ])])
    error_message = "timeout_seconds must be a whole number from 15 to 840, and no longer than the rate (rate(1 minute) allows 60)."
  }

  validation {
    condition = alltrue([for c in values(var.canaries) : alltrue([
      c.memory_mb == 0 ? true : c.memory_mb >= 960 && c.memory_mb <= 3008 && c.memory_mb % 64 == 0,
      contains([0, 1, 2], c.retries),
    ])])
    error_message = "memory_mb must be 0 (AWS's default) or a multiple of 64 from 960 to 3008; retries 0, 1 or 2."
  }

  validation {
    # https://docs.aws.amazon.com/lambda/latest/dg/configuration-envvars.html#configuration-envvars-runtime
    condition = alltrue([for c in values(var.canaries) : alltrue([
      alltrue([for k in keys(c.environment) : can(regex("^[A-Za-z][A-Za-z0-9_]+$", k))]),
      length(setintersection(keys(c.environment), ["_HANDLER", "_X_AMZN_TRACE_ID", "AWS_DEFAULT_REGION", "AWS_REGION", "AWS_EXECUTION_ENV", "AWS_LAMBDA_FUNCTION_NAME", "AWS_LAMBDA_FUNCTION_MEMORY_SIZE", "AWS_LAMBDA_FUNCTION_VERSION", "AWS_LAMBDA_INITIALIZATION_TYPE", "AWS_LAMBDA_LOG_GROUP_NAME", "AWS_LAMBDA_LOG_STREAM_NAME", "AWS_ACCESS_KEY", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "AWS_LAMBDA_RUNTIME_API", "LAMBDA_TASK_ROOT", "LAMBDA_RUNTIME_DIR"])) == 0,
      sum(concat([0], [for k, v in c.environment : length(k) + length(v)])) <= 4096,
    ])])
    error_message = "environment keys must start with a letter, be at least two letters, digits or underscores, and not be reserved by Lambda (AWS_REGION, _HANDLER, ...); keys and values together at most 4 KB."
  }

  validation {
    condition = alltrue(flatten([for c in values(var.canaries) : concat(
      [for a in c.secret_arns : can(regex("^arn:aws[a-z-]*:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:[A-Za-z0-9/_+=.@-]+$", a))],
      [c.region == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", c.region))],
      [length(c.vpc_subnet_ids) == 0 ? length(c.vpc_security_group_ids) == 0 : length(c.vpc_security_group_ids) > 0],
      [for s in c.vpc_subnet_ids : can(regex("^subnet-[0-9a-f]{8,17}$", s))],
      [for s in c.vpc_security_group_ids : can(regex("^sg-[0-9a-f]{8,17}$", s))],
    )]))
    error_message = "secret_arns must be Secrets Manager secret ARNs; region empty or a Region name; vpc_subnet_ids and vpc_security_group_ids both set (subnet-..., sg-...) or both empty."
  }

  validation {
    condition = alltrue([for c in values(var.canaries) : alltrue([
      contains(["", "info", "warning", "high", "critical"], c.alarm_severity),
      contains(["info", "warning", "high", "critical"], c.duration_alarm_severity),
      c.alarm_success_percent > 0 && c.alarm_success_percent <= 100,
      c.duration_alarm_ms >= 0,
    ])])
    error_message = "alarm_severity must be empty, info, warning, high or critical; duration_alarm_severity one of the four; alarm_success_percent above 0 and at most 100; duration_alarm_ms 0 or more."
  }

  validation {
    # Deprecated runtimes cannot be used to create a canary.
    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Runtime_Support_Policy.html
    condition = alltrue([for c in values(var.canaries) : c.runtime_version == "" ? true : alltrue([
      can(regex("^syn-(nodejs-puppeteer|nodejs-playwright|python-selenium|nodejs|java)-[0-9]+\\.[0-9]+$", c.runtime_version)),
      !can(regex("^syn-(nodejs-puppeteer-([3-6]\\.[0-9]+|7\\.0)|python-selenium-([1-4]\\.[0-9]+|5\\.[01])|nodejs-2\\.[0-2])$", c.runtime_version)),
    ])])
    error_message = "runtime_version must be a current Synthetics runtime (syn-nodejs-puppeteer-X.Y, syn-nodejs-playwright-X.Y, syn-python-selenium-X.Y, syn-nodejs-X.Y, syn-java-X.Y), not a deprecated one (syn-nodejs-puppeteer-7.0 and older, syn-python-selenium-5.1 and older)."
  }

  validation {
    # The module packages code as nodejs/node_modules/<file>.js, the Puppeteer layout.
    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries_WritingCanary_Nodejs_Pup.html
    condition = alltrue([for c in values(var.canaries) : c.runtime_version == "" ? true : (
      c.kind == "script" ? (c.script.file == "" ? true : startswith(c.runtime_version, "syn-nodejs-puppeteer-")) : (
        can(regex("^syn-nodejs-puppeteer-(1[4-9]|[2-9][0-9])\\.[0-9]+$", c.runtime_version)) ? true : can(regex("^syn-nodejs-puppeteer-13\\.[1-9]$", c.runtime_version))
      )
    )])
    error_message = "heartbeat, mfe and api canaries need syn-nodejs-puppeteer-13.1 or later (the @aws/synthetics-puppeteer namespace); a script.file canary needs a syn-nodejs-puppeteer runtime. Other runtimes take a zip from script.s3_bucket."
  }
}

variable "runtime_version" {
  description = "Runtime for canaries that do not set their own: syn-nodejs-puppeteer 13.1 or later, which the generated heartbeat, mfe and api scripts need. Changing it updates every such canary in place (and its schedule restarts). https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Library_nodejs_puppeteer.html"
  type        = string
  default     = "syn-nodejs-puppeteer-19.0"
  nullable    = false

  validation {
    condition     = can(regex("^syn-nodejs-puppeteer-(1[4-9]|[2-9][0-9])\\.[0-9]+$", var.runtime_version)) ? true : can(regex("^syn-nodejs-puppeteer-13\\.[1-9]$", var.runtime_version))
    error_message = "runtime_version must be syn-nodejs-puppeteer-13.1 or later: the generated scripts load @aws/synthetics-puppeteer, which older runtimes do not have."
  }
}

variable "artifacts" {
  description = <<-EOT
    Where run artifacts (screenshots, HAR files, reports, logs) go. Each canary writes under <prefix><canary name>/.
    - bucket_name: an existing bucket (no dots; for example a modules/s3 bucket). Empty: the module creates <name>-synthetics-<account>-<region>, private, TLS-only, encrypted, expiring objects after the longer of the two retention periods. With your own bucket, apply output.artifact_bucket_requirements (the lifecycle rule bounds its cost; S3 Standard is $0.023-0.024 per GB-month).
    - bucket_region: the bucket's Region when bucket_name is set; empty: the provider's Region.
    - prefix: key prefix, empty or ending in /.
    - kms_key_arn: customer managed key for the artifacts (SSE-KMS); see output.kms_key_policy_requirements. Empty: SSE-S3.
    - success_retention_days / failure_retention_days: how long Synthetics keeps the record of successful and failed runs (1-455). Every run of a rate(1 minute) canary stores screenshots and a HAR file, so success retention is the growing line.
    - force_destroy: let destroy delete a module-created bucket that still holds artifacts.
  EOT
  type = object({
    bucket_name            = optional(string, "")
    bucket_region          = optional(string, "")
    prefix                 = optional(string, "")
    kms_key_arn            = optional(string, "")
    success_retention_days = optional(number, 7)
    failure_retention_days = optional(number, 31)
    force_destroy          = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    # https://docs.aws.amazon.com/AmazonSynthetics/latest/APIReference/API_CreateCanary.html
    condition = alltrue([
      var.artifacts.bucket_name == "" ? true : can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.artifacts.bucket_name)),
      var.artifacts.bucket_region == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", var.artifacts.bucket_region)),
      var.artifacts.prefix == "" ? true : can(regex("^[A-Za-z0-9!_.*'()-][A-Za-z0-9!_.*'()/-]*/$", var.artifacts.prefix)),
      var.artifacts.kms_key_arn == "" ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$", var.artifacts.kms_key_arn)),
    ])
    error_message = "artifacts: bucket_name a bucket name without dots (Synthetics refuses them); bucket_region a Region name; prefix empty or ending in / without a leading /; kms_key_arn a KMS key ARN (not an alias)."
  }

  validation {
    condition = alltrue([for d in [var.artifacts.success_retention_days, var.artifacts.failure_retention_days] :
    d >= 1 && d <= 455 && floor(d) == d])
    error_message = "success_retention_days and failure_retention_days must be whole numbers of days from 1 to 455."
  }
}

variable "logs" {
  description = "The canaries' Lambda log groups (/aws/lambda/cwsyn-<canary>-<id>). managed = true: the module creates each group once the canary exists, with retention_days and the customer managed key kms_key_arns names for the canary's Region (Region => key ARN; when set, every canary Region needs one, since CloudWatch Logs uses only a key in the group's Region), and the canary role may not create one itself, so the log of a run that starts before the group exists is lost. managed = false: Lambda creates the group on the first run and keeps every line forever. Storage is about $0.03 per GB-month; ingestion about $0.50-0.60 per GB."
  type = object({
    managed        = optional(bool, true)
    retention_days = optional(number, 30)
    kms_key_arns   = optional(map(string), {})
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.logs.retention_days),
      alltrue([for r, a in var.logs.kms_key_arns : can(regex("^arn:aws[a-z-]*:kms:${r}:[0-9]{12}:key/[0-9a-f-]+$", a))]),
      var.logs.managed ? true : length(var.logs.kms_key_arns) == 0,
    ])
    error_message = "logs.retention_days must be a period CloudWatch Logs accepts (1, 3, 5, 7, 14, 30, ... 3653); kms_key_arns maps a Region to a KMS key ARN in that Region, and only with managed = true (the module cannot encrypt a group Lambda creates)."
  }
}

variable "alarm_topic_arns" {
  description = "SNS topic per severity (info, warning, high, critical), the shape of keel-signals' topic_arns. Each canary's alarms notify the topic of their severity, on ALARM and OK. Empty: no alarms. Each alarm costs $0.10 a month (standard resolution). Alarms live in the canary's Region."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for s, a in var.alarm_topic_arns : contains(["info", "warning", "high", "critical"], s) ? can(regex("^arn:aws[a-z-]*:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]{1,256}(\\.fifo)?$", a)) : false])
    error_message = "alarm_topic_arns keys must be info, warning, high or critical, and values SNS topic ARNs."
  }
}

variable "alarm_evaluation" {
  description = "How the alarms judge: period_seconds (at least the canary's rate, which the module applies), evaluation_periods and datapoints_to_alarm, and missing_data for rate-scheduled canaries: breaching (default) alarms when a canary stops reporting, which is how a stopped or broken canary looks. cron canaries always treat missing data as not breaching."
  type = object({
    period_seconds      = optional(number, 300)
    evaluation_periods  = optional(number, 2)
    datapoints_to_alarm = optional(number, 2)
    missing_data        = optional(string, "breaching")
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      var.alarm_evaluation.period_seconds >= 60 && var.alarm_evaluation.period_seconds % 60 == 0,
      var.alarm_evaluation.evaluation_periods >= 1 && floor(var.alarm_evaluation.evaluation_periods) == var.alarm_evaluation.evaluation_periods,
      var.alarm_evaluation.datapoints_to_alarm >= 1 && var.alarm_evaluation.datapoints_to_alarm <= var.alarm_evaluation.evaluation_periods,
      contains(["breaching", "notBreaching", "ignore", "missing"], var.alarm_evaluation.missing_data),
    ])
    error_message = "alarm_evaluation: period_seconds a multiple of 60; evaluation_periods 1 or more; datapoints_to_alarm from 1 to evaluation_periods; missing_data breaching, notBreaching, ignore or missing."
  }
}

variable "group" {
  description = "Put the canaries in a Synthetics group named after var.name, for one view of their results across Regions. A group holds at most 10 canaries; an account at most 20 groups. Free."
  type        = bool
  default     = true
  nullable    = false
}

variable "role_permissions_boundary_arn" {
  description = "Permissions boundary for the canary roles. Empty: none."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.role_permissions_boundary_arn == "" ? true : can(regex("^arn:aws[a-z-]*:iam::([0-9]{12}|aws):policy/.+$", var.role_permissions_boundary_arn))
    error_message = "role_permissions_boundary_arn must be empty or an IAM policy ARN."
  }
}

variable "tags" {
  description = "Tags for every resource. The module adds ManagedBy and Module last, so they cannot be overridden. A canary's own tags (canaries.tags) are merged over these on its canary, role, log group and alarms."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "acknowledged_checks" {
  description = "Names of advisory checks whose warning is intended here (README, \"Advisory checks\"). An acknowledged check stays silent and is listed in output.governance."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for c in var.acknowledged_checks : contains(["failures_reach_someone", "artifacts_use_a_customer_key", "log_retention_is_bounded", "no_secrets_in_canary_config", "targets_use_https", "script_code_is_versioned", "canaries_are_started"], c)])
    error_message = "acknowledged_checks names a check that does not exist. README \"Advisory checks\" lists them."
  }
}
