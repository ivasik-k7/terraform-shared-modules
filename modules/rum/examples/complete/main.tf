# Every input: the CDN loader with its CSP hash, cookies (consent acknowledged), X-Ray,
# custom events, log copies, per-route metrics, every alarm, a permissions boundary.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "permissions_boundary_arn" {
  description = "Boundary the estate requires on every IAM role."
  type        = string
  default     = "arn:aws:iam::111122223333:policy/estate-boundary"
}

module "rum" {
  source = "../.."

  name    = "shop-web"
  domains = ["shop.example.com", "www.shop.example.com"]
  region  = "eu-west-2"

  session_sample_rate  = 0.25
  telemetries          = ["errors", "performance", "http"]
  allow_cookies        = true
  enable_xray          = true
  record_resource_urls = false
  custom_events        = true
  cw_log_enabled       = true

  pages = {
    favorite = ["/", "/catalog", "/checkout"]
    excluded = ["https://shop.example.com/account/statements"]
  }

  authorization = { mode = "cognito" }
  guest_role = {
    path                     = "/rum/"
    permissions_boundary_arn = var.permissions_boundary_arn
  }

  web_client = {
    delivery            = "cdn"
    version             = "3.2.1"
    application_version = "2026.12.1"
  }

  extended_metrics = {
    page_ids = ["/catalog", "/checkout"]
    metrics  = ["JsErrorCount", "Http5xxCount", "WebVitalsLargestContentfulPaint"]
  }

  alarm_topic_arns = {
    info     = "arn:aws:sns:eu-west-2:111122223333:signals-info"
    warning  = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high     = "arn:aws:sns:eu-west-2:111122223333:signals-high"
    critical = "arn:aws:sns:eu-west-2:111122223333:signals-critical"
  }
  alarms = {
    js_errors_per_page_view = { threshold = 0.05, severity = "high" }
    http_5xx_per_page_view  = { threshold = 0.02, severity = "critical" }
    lcp_p75_ms              = { threshold = 2500, severity = "warning" }
    inp_p75_ms              = { threshold = 200, severity = "info" }
    navigation_p90_ms       = { threshold = 4000, severity = "warning" }
    min_sessions            = { threshold = 1, severity = "high" }
    period_seconds          = 300
    evaluation_periods      = 3
    datapoints_to_alarm     = 3
  }

  tags                = { CostCentre = "cc-1234", Owner = "web-platform" }
  acknowledged_checks = ["cookies_need_consent"]
}

output "web_client_snippet" {
  description = "Put first in the shell's <head> as <script>SNIPPET</script>, unchanged."
  value       = module.rum.web_client_snippet
}

output "csp_sources" {
  description = "connect-src and script-src entries, the snippet's hash included."
  value       = module.rum.csp_sources
}

output "extended_metric_definitions" {
  description = "Run its command once after the apply."
  value       = module.rum.extended_metric_definitions
}

output "governance" {
  description = "The posture, for the change review."
  value       = module.rum.governance
}

output "deployer_requirements" {
  description = "Attach iam_policy to the apply role."
  value       = module.rum.deployer_requirements
}
