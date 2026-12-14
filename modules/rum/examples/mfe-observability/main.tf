# RUM on a micro-frontend site behind modules/cloudfront, whose CSP admits exactly
# what the web client needs, with alarms to modules/keel-signals' severity topics.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "domain" {
  description = "The shell's host name: the distribution's alias and the app monitor's domain."
  type        = string
  default     = "shop.example.com"
}

variable "certificate_arn" {
  description = "ACM certificate for the domain, in us-east-1 (modules/acm, for_cloudfront = true)."
  type        = string
  default     = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
}

variable "web_acl_arn" {
  description = "CLOUDFRONT-scope web ACL (modules/wafv2)."
  type        = string
  default     = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/shop-edge/11111111-2222-3333-4444-555555555555"
}

module "signals" {
  source = "../../../keel-signals"

  name = "shop"
}

# RUM takes the domain, not the distribution, so the distribution can take
# RUM's CSP sources without a cycle.
module "rum" {
  source = "../.."

  name    = "shop"
  domains = [var.domain]

  pages = { favorite = ["/", "/catalog", "/checkout"] }

  extended_metrics = { page_ids = ["/catalog", "/checkout"] }

  alarm_topic_arns = module.signals.topic_arns
  alarms = {
    min_sessions = { threshold = 1, severity = "high" }
  }
}

locals {
  csp = join("; ", [
    "default-src 'self'",
    join(" ", concat(["script-src 'self'"], module.rum.csp_sources.script_src)),
    join(" ", concat(["connect-src 'self'"], module.rum.csp_sources.connect_src)),
    "frame-ancestors 'none'",
    "object-src 'none'",
  ])
}

module "cdn" {
  source = "../../../cloudfront"

  name    = "shop"
  origins = { site = { type = "s3", bucket_name = "shop-frontends-111122223333" } }
  behaviors = {
    shell = { path_pattern = "*", target_origin = "site", spa_index = "index.html" }
  }

  security_headers = { content_security_policy = local.csp }

  aliases         = [var.domain]
  certificate_arn = var.certificate_arn
  web_acl_arn     = var.web_acl_arn
}

output "web_client_config" {
  description = "For the shell's build: new AwsRum(application_id, application_version, region, config)."
  value       = module.rum.web_client_config
}

output "content_security_policy" {
  description = "The CSP the distribution sends, with RUM's origins in it."
  value       = local.csp
}

output "extended_metric_definitions" {
  description = "Per-route metrics for the catalog and checkout micro-frontends: run its command once after the apply."
  value       = module.rum.extended_metric_definitions
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = merge(module.rum.verify_commands, { distribution = module.cdn.verify_commands.distribution })
}
