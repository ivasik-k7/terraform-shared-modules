variable "create" {
  description = "Create the resources. false plans nothing and leaves every output null."
  type        = bool
  default     = true
  nullable    = false
}

variable "name" {
  description = "App monitor name: the application_name dimension of every AWS/RUM metric, and the base of the identity pool and guest role names. Changing it replaces the app monitor (a new app monitor ID, so the shell must be rebuilt with the new web_client_config) and the identity pool."
  type        = string
  nullable    = false

  validation {
    # CreateAppMonitor Name: 1-255 of letters, digits . - _ #, not starting with a dot.
    # https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_CreateAppMonitor.html
    condition     = can(regex("^[A-Za-z0-9_#-][A-Za-z0-9._#-]{0,254}$", var.name))
    error_message = "name must be 1-255 of letters, digits, '.', '-', '_' and '#', and must not start with a dot."
  }
}

variable "domains" {
  description = "Domains the web client may send from: the shell's host names, usually the CloudFront distribution's aliases (shop.example.com), or its dxxxx.cloudfront.net name. 1 to 5 entries; a leading *. allows every subdomain. RUM accepts events only from pages on these domains."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.domains) >= 1 && length(var.domains) <= 5 && length(distinct(var.domains)) == length(var.domains)
    error_message = "domains must hold 1 to 5 distinct domains (CreateAppMonitor DomainList)."
  }

  validation {
    # A subset of CreateAppMonitor's Domain pattern: localhost, an IPv4 address, or a name with an optional leading *.
    condition = alltrue([for d in var.domains : length(d) <= 253 && (
      d == "localhost" ? true : can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}$|^(\\*\\.)?([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+([A-Za-z][A-Za-z0-9-]{0,61}[A-Za-z0-9]|\\*)$", d))
    )])
    error_message = "Each domain must be a host name without scheme, port or path (shop.example.com, *.example.com), localhost, or an IPv4 address."
  }
}

variable "region" {
  description = "Region of the app monitor, its identity pool and its alarms. Empty: the provider's Region. RUM must be offered in it (README, Requirements); the web client then sends to dataplane.rum.<region>.amazonaws.com."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.region == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", var.region))
    error_message = "region must be empty (the provider's Region) or a Region name such as eu-west-2."
  }
}

variable "session_sample_rate" {
  description = "Share of user sessions recorded, 0 to 1. The bill is $1 per 100,000 events (COSTS.md): a session of 10 page views with errors, performance and http telemetry sends roughly 50-100 events, so 100,000 sessions a month cost about $5-10 at 0.1 and $50-100 at 1. The web client samples in the browser, so web_client_config carries the same rate."
  type        = number
  default     = 0.1
  nullable    = false

  validation {
    condition     = var.session_sample_rate >= 0 && var.session_sample_rate <= 1
    error_message = "session_sample_rate must be from 0 to 1 (0.1 records 10% of sessions)."
  }
}

variable "telemetries" {
  description = "What the web client records: errors (unhandled JavaScript errors), performance (page and resource load times, Core Web Vitals), http (failed fetch and XMLHttpRequest calls). Each adds events, so cost. Empty records only session starts and page views."
  type        = list(string)
  default     = ["errors", "performance", "http"]
  nullable    = false

  validation {
    condition     = alltrue([for t in var.telemetries : contains(["errors", "performance", "http"], t)]) && length(distinct(var.telemetries)) == length(var.telemetries)
    error_message = "telemetries must be distinct values from errors, performance and http."
  }
}

variable "allow_cookies" {
  description = "Let the web client set the cwr_s (session) and cwr_u (anonymous user) cookies, so RUM can count unique users, errors per session and user journeys. Off by default: cookies are subject to consent rules in many jurisdictions, and turning them on needs the site's consent banner and privacy notice to cover them first."
  type        = bool
  default     = false
  nullable    = false
}

variable "enable_xray" {
  description = "Trace sampled sessions' fetch and XMLHttpRequest calls in AWS X-Ray, so client pages appear in Application Signals next to the services they call. Needs http in telemetries. X-Ray traces are billed by X-Ray (about $5 per million recorded)."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = var.enable_xray ? contains(var.telemetries, "http") : true
    error_message = "enable_xray needs \"http\" in telemetries: the web client records X-Ray traces only for the HTTP telemetry, so without it nothing is traced."
  }
}

variable "record_resource_urls" {
  description = "Record the URL of every resource the page downloads (scripts, images, API calls). Off by default: URLs can carry personal data (account numbers, e-mail addresses in query strings), which then sits in RUM for 30 days. Goes into web_client_config as recordResourceUrl."
  type        = bool
  default     = false
  nullable    = false
}

variable "pages" {
  description = <<-EOT
    Page filters of the app monitor, each at most 50 entries.
    - favorite: page IDs (paths such as /checkout) shown with a star in the RUM console: one per micro-frontend's entry route makes them easy to find.
    - included: full URLs (https://shop.example.com/checkout) to record; nothing else is recorded. Not with excluded.
    - excluded: full URLs never to record (a page that shows personal data, an internal admin route). Not with included.
  EOT
  type = object({
    favorite = optional(list(string), [])
    included = optional(list(string), [])
    excluded = optional(list(string), [])
  })
  default  = {}
  nullable = false

  validation {
    condition     = length(var.pages.favorite) <= 50 && length(var.pages.included) <= 50 && length(var.pages.excluded) <= 50
    error_message = "pages.favorite, pages.included and pages.excluded hold at most 50 entries each."
  }

  validation {
    # https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_AppMonitorConfiguration.html
    condition     = length(var.pages.included) == 0 ? true : length(var.pages.excluded) == 0
    error_message = "Set pages.included or pages.excluded, not both: RUM refuses an app monitor configuration with both."
  }

  validation {
    condition     = alltrue([for u in concat(var.pages.included, var.pages.excluded) : length(u) <= 1260 && can(regex("^https?://[^/\\s]+\\.[A-Za-z0-9()]{1,6}", u))])
    error_message = "pages.included and pages.excluded take full URLs with scheme (https://shop.example.com/checkout), at most 1260 characters each."
  }
}

variable "custom_events" {
  description = "Accept custom events the application records with recordEvent (a micro-frontend's business events: basket_add, payment_submitted). They are billed as RUM events like any other. Off: RUM drops them."
  type        = bool
  default     = false
  nullable    = false
}

variable "cw_log_enabled" {
  description = "Also copy every RUM event to a CloudWatch Logs log group in this account, which RUM creates and names (output.app_monitor.cw_log_group); RUM itself keeps events 30 days. The group is created with 30 days' retention and is not managed by this module. Billed as log ingestion and storage (about $0.50 per GB ingested; a RUM event is about 1 KB). Needs logs:PutResourcePolicy for the deployer."
  type        = bool
  default     = false
  nullable    = false
}

variable "authorization" {
  description = <<-EOT
    How the browser gets permission to send events (rum:PutRumEvents).
    - mode = "cognito" (default): the module creates an identity pool that allows unauthenticated (guest) identities and a guest role that may only send to this app monitor. The web client uses the enhanced flow (identityPoolId only). Identity pools are free.
    - mode = "existing_identity_pool": identity_pool_id (in the app monitor's Region) of a pool you own; its unauthenticated role needs output.put_events_policy. Give guest_role_arn only if the pool uses the basic (classic) flow: the web client then calls STS as well.
    - mode = "app_credentials": no identity pool; the application forwards credentials it obtains itself (setAwsCredentials). The role behind them needs output.put_events_policy.
    Resource-based (public) app monitor policies are not offered: the provider has no resource for them.
  EOT
  type = object({
    mode             = optional(string, "cognito")
    identity_pool_id = optional(string, "")
    guest_role_arn   = optional(string, "")
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["cognito", "existing_identity_pool", "app_credentials"], var.authorization.mode)
    error_message = "authorization.mode must be cognito, existing_identity_pool or app_credentials."
  }

  validation {
    condition     = var.authorization.mode == "existing_identity_pool" ? can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+:[0-9a-f-]{36}$", var.authorization.identity_pool_id)) : var.authorization.identity_pool_id == ""
    error_message = "authorization.identity_pool_id is required with mode = existing_identity_pool (<region>:<uuid>) and must be empty otherwise."
  }

  validation {
    condition     = var.authorization.mode == "existing_identity_pool" ? (var.authorization.guest_role_arn == "" ? true : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/", var.authorization.guest_role_arn))) : var.authorization.guest_role_arn == ""
    error_message = "authorization.guest_role_arn must be an IAM role ARN, and is only for mode = existing_identity_pool."
  }
}

variable "guest_role" {
  description = "IAM settings of the guest role the module creates with authorization.mode = cognito: path, and a permissions boundary ARN where the estate requires one on every role (empty: none)."
  type = object({
    path                     = optional(string, "/")
    permissions_boundary_arn = optional(string, "")
  })
  default  = {}
  nullable = false

  validation {
    condition     = can(regex("^/([\\x21-\\x7E]{0,510}/)?$", var.guest_role.path))
    error_message = "guest_role.path must start and end with / (for example /rum/)."
  }

  validation {
    condition     = var.guest_role.permissions_boundary_arn == "" ? true : can(regex("^arn:aws[a-z-]*:iam::([0-9]{12}|aws):policy/", var.guest_role.permissions_boundary_arn))
    error_message = "guest_role.permissions_boundary_arn must be empty or an IAM policy ARN."
  }
}

variable "web_client" {
  description = <<-EOT
    How the shell loads the CloudWatch RUM web client; decides csp_sources.script_src and whether web_client_snippet is emitted.
    - delivery = "npm" (default): bundled into the shell from the aws-rum-web package; no extra script origin, not blocked by ad blockers.
    - delivery = "cdn": the inline snippet loads cwr.js from client.rum.us-east-1.amazonaws.com at version (default 3.2.1, an exact release; 3.x floats to every new release).
    - delivery = "self_hosted": the inline snippet loads cwr.js from url, a copy you serve (an absolute https URL or a path on the site).
    - application_version: the version the web client reports (the shell's release), default 1.0.0.
  EOT
  type = object({
    delivery            = optional(string, "npm")
    version             = optional(string, "3.2.1")
    url                 = optional(string, "")
    application_version = optional(string, "1.0.0")
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["npm", "cdn", "self_hosted"], var.web_client.delivery)
    error_message = "web_client.delivery must be npm, cdn or self_hosted."
  }

  validation {
    # https://github.com/aws-observability/aws-rum-web/blob/main/docs/cdn_installation.md
    condition     = can(regex("^[0-9]+\\.(x|[0-9]+\\.(x|[0-9]+))$", var.web_client.version))
    error_message = "web_client.version must be a CDN version path: 3.x, 3.2.x or 3.2.1."
  }

  validation {
    condition     = var.web_client.delivery == "self_hosted" ? can(regex("^(https://[^/\\s'\"]+)?/[^\\s'\"]*\\.js$", var.web_client.url)) : var.web_client.url == ""
    error_message = "web_client.url is required with delivery = self_hosted (https://cdn.example.com/rum/cwr.js or /assets/cwr.js) and must be empty otherwise."
  }

  validation {
    condition     = can(regex("^[A-Za-z0-9._+-]{1,64}$", var.web_client.application_version))
    error_message = "web_client.application_version must be 1-64 of letters, digits, '.', '_', '+' and '-'."
  }
}

variable "extended_metrics" {
  description = <<-EOT
    Per-page metrics, for one dashboard and alarm per micro-frontend route. Set page_ids and the module creates the app monitor's CloudWatch metrics destination and emits output.extended_metric_definitions, one definition per metric and page ID, for `aws rum batch-create-rum-metric-definitions` (the provider has no resource for metric definitions). RUM does not charge for extended metrics of its default metrics; CloudWatch may for alarms and dashboards on them.
    - page_ids: page IDs (the path the web client records, such as /checkout). page_ids x metrics is at most 2000, RUM's limit per destination.
    - metrics: JsErrorCount, Http4xxCount, Http5xxCount, PageViewCount, PerformanceNavigationDuration, WebVitalsLargestContentfulPaint, WebVitalsCumulativeLayoutShift.
  EOT
  type = object({
    page_ids = optional(list(string), [])
    metrics  = optional(list(string), ["JsErrorCount", "Http5xxCount", "WebVitalsLargestContentfulPaint", "PerformanceNavigationDuration"])
  })
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for p in var.extended_metrics.page_ids : can(regex("^/\\S*$", p))]) && length(distinct(var.extended_metrics.page_ids)) == length(var.extended_metrics.page_ids)
    error_message = "extended_metrics.page_ids must be distinct page IDs: paths starting with / (the default page ID is window.location.pathname), without whitespace."
  }

  validation {
    # A destination holds 2000 definitions, one per metric and dimension value.
    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-custom-and-extended-metrics.html
    condition     = length(var.extended_metrics.page_ids) * length(var.extended_metrics.metrics) <= 2000
    error_message = "extended_metrics: page_ids x metrics exceeds the 2000 definitions a metrics destination holds."
  }

  validation {
    condition     = length(var.extended_metrics.metrics) >= 1 && length(distinct(var.extended_metrics.metrics)) == length(var.extended_metrics.metrics) && alltrue([for m in var.extended_metrics.metrics : contains(["JsErrorCount", "Http4xxCount", "Http5xxCount", "PageViewCount", "PerformanceNavigationDuration", "WebVitalsLargestContentfulPaint", "WebVitalsCumulativeLayoutShift"], m)])
    error_message = "extended_metrics.metrics must list one or more distinct names from JsErrorCount, Http4xxCount, Http5xxCount, PageViewCount, PerformanceNavigationDuration, WebVitalsLargestContentfulPaint, WebVitalsCumulativeLayoutShift."
  }
}

variable "alarm_topic_arns" {
  description = "SNS topic ARN per severity (info, warning, high, critical): the shape keel-signals emits as topic_arns, so alarm_topic_arns = module.signals.topic_arns composes. Every alarm notifies the topic of its severity, on alarm and on recovery. Empty: no alarms. Each alarm is $0.10 per alarm metric per month (the error-rate alarms divide two metrics, so $0.20)."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for k in keys(var.alarm_topic_arns) : contains(["info", "warning", "high", "critical"], k)])
    error_message = "alarm_topic_arns keys must be severities: info, warning, high, critical."
  }

  validation {
    condition     = alltrue([for a in values(var.alarm_topic_arns) : can(regex("^arn:aws[a-z-]*:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", a))])
    error_message = "alarm_topic_arns values must be standard SNS topic ARNs (alarms cannot notify FIFO topics)."
  }
}

variable "alarms" {
  description = <<-EOT
    Alarms on the AWS/RUM metrics of the app monitor, created only with alarm_topic_arns. Each has a threshold (0 turns it off) and a severity, which must be a key of alarm_topic_arns. They see only sampled sessions.
    - js_errors_per_page_view: JavaScript errors per page view (JsErrorCount / PageViewCount), default 0.1, warning. A remote entry that throws on load shows here first.
    - http_5xx_per_page_view: failed (5xx) fetch and XMLHttpRequest calls per page view, default 0.05, high. Needs http in telemetries.
    - lcp_p75_ms: Largest Contentful Paint, 75th percentile, in ms, default 2500, warning. Needs performance.
    - inp_p75_ms: Interaction to Next Paint, 75th percentile, in ms, default 0 (off), warning. Needs performance.
    - navigation_p90_ms: page load (PerformanceNavigationDuration), 90th percentile, in ms, default 0 (off), warning. Needs performance.
    - min_sessions: alarm when fewer sessions than this start in a period, and when none are reported at all, default 0 (off), high. Catches a web client that stopped reporting (a CSP or credential failure); set it below the quietest period's traffic times session_sample_rate.
    - period_seconds (300), evaluation_periods (3), datapoints_to_alarm (2).
  EOT
  type = object({
    js_errors_per_page_view = optional(object({ threshold = optional(number, 0.1), severity = optional(string, "warning") }), {})
    http_5xx_per_page_view  = optional(object({ threshold = optional(number, 0.05), severity = optional(string, "high") }), {})
    lcp_p75_ms              = optional(object({ threshold = optional(number, 2500), severity = optional(string, "warning") }), {})
    inp_p75_ms              = optional(object({ threshold = optional(number, 0), severity = optional(string, "warning") }), {})
    navigation_p90_ms       = optional(object({ threshold = optional(number, 0), severity = optional(string, "warning") }), {})
    min_sessions            = optional(object({ threshold = optional(number, 0), severity = optional(string, "high") }), {})
    period_seconds          = optional(number, 300)
    evaluation_periods      = optional(number, 3)
    datapoints_to_alarm     = optional(number, 2)
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      var.alarms.js_errors_per_page_view.threshold >= 0, var.alarms.http_5xx_per_page_view.threshold >= 0,
      var.alarms.lcp_p75_ms.threshold >= 0, var.alarms.inp_p75_ms.threshold >= 0,
      var.alarms.navigation_p90_ms.threshold >= 0, var.alarms.min_sessions.threshold >= 0,
      contains([60, 300, 900, 3600], var.alarms.period_seconds),
      var.alarms.evaluation_periods >= 1,
      var.alarms.datapoints_to_alarm >= 1, var.alarms.datapoints_to_alarm <= var.alarms.evaluation_periods,
    ])
    error_message = "alarms: thresholds are 0 (off) or more, period_seconds is 60, 300, 900 or 3600, and 1 <= datapoints_to_alarm <= evaluation_periods."
  }

  validation {
    condition = alltrue([for a in [
      var.alarms.js_errors_per_page_view, var.alarms.http_5xx_per_page_view, var.alarms.lcp_p75_ms,
      var.alarms.inp_p75_ms, var.alarms.navigation_p90_ms, var.alarms.min_sessions,
    ] : contains(["info", "warning", "high", "critical"], a.severity)])
    error_message = "alarms: every severity must be info, warning, high or critical."
  }

  validation {
    condition = length(var.alarm_topic_arns) == 0 ? true : alltrue([for a in [
      var.alarms.js_errors_per_page_view, var.alarms.http_5xx_per_page_view, var.alarms.lcp_p75_ms,
      var.alarms.inp_p75_ms, var.alarms.navigation_p90_ms, var.alarms.min_sessions,
    ] : a.threshold == 0 ? true : contains(keys(var.alarm_topic_arns), a.severity)])
    error_message = "alarms: an alarm that is on has a severity with no topic in alarm_topic_arns, so it would notify nobody. Add the topic, change the alarm's severity, or set its threshold to 0."
  }

  validation {
    condition = length(var.alarm_topic_arns) == 0 ? true : alltrue([
      var.alarms.http_5xx_per_page_view.threshold == 0 ? true : contains(var.telemetries, "http"),
      var.alarms.lcp_p75_ms.threshold == 0 ? true : contains(var.telemetries, "performance"),
      var.alarms.inp_p75_ms.threshold == 0 ? true : contains(var.telemetries, "performance"),
      var.alarms.navigation_p90_ms.threshold == 0 ? true : contains(var.telemetries, "performance"),
      var.alarms.js_errors_per_page_view.threshold == 0 ? true : contains(var.telemetries, "errors"),
    ])
    error_message = "alarms: an alarm is on whose metric the chosen telemetries never produce, so it could never fire (http_5xx needs http; lcp, inp and navigation need performance; js_errors needs errors). Add the telemetry or set the alarm's threshold to 0."
  }
}

variable "tags" {
  description = "Tags for every resource. The module adds ManagedBy and Module last, so they cannot be overridden."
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
    condition     = alltrue([for c in var.acknowledged_checks : contains(["alarms_notify_someone", "cookies_need_consent", "resource_urls_are_recorded"], c)])
    error_message = "acknowledged_checks names a check that does not exist. README \"Advisory checks\" lists them."
  }
}
