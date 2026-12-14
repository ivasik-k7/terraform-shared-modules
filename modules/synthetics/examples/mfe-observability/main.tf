# Canaries for a micro-frontend site served by modules/cloudfront: the shell
# renders and every remote entry is served as code, through the CDN itself.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
    archive = { source = "hashicorp/archive", version = ">= 2.7.1, < 3.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "site_origin" {
  description = "The site's origin with its custom domain, for example https://shop.example.com. Empty: the distribution's *.cloudfront.net name."
  type        = string
  default     = ""
}

variable "alarm_topic_arns" {
  description = "Severity topics: module.signals.topic_arns from keel-signals."
  type        = map(string)
  default = {
    warning  = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high     = "arn:aws:sns:eu-west-2:111122223333:signals-high"
    critical = "arn:aws:sns:eu-west-2:111122223333:signals-critical"
  }
}

module "cdn" {
  source = "../../../cloudfront"

  name    = "shop-obs"
  origins = { site = { type = "s3", bucket_name = "shop-obs-frontends-111122223333" } }

  behaviors = {
    shell = { path_pattern = "*", target_origin = "site", spa_index = "index.html", release_key = "shell" }
    catalog = {
      order         = 10
      path_pattern  = "/catalog/*"
      target_origin = "site"
      release_key   = "catalog"
      entry_points  = ["remoteEntry.js", "mf-manifest.json"]
    }
  }
  release_versions = { shell = "v1", catalog = "v1" }

  acknowledged_checks = ["web_acl_is_attached", "viewer_tls_floor_is_enforced"]
}

locals {
  # The release router serves each remote's active version at its unversioned entry URL.
  site = var.site_origin != "" ? var.site_origin : "https://${module.cdn.distribution.domain_name}"
}

module "synthetics" {
  source = "../.."

  name = "shop-obs"

  canaries = {
    shell = {
      kind           = "mfe"
      shell_url      = "${local.site}/"
      shell_selector = "#root"
      remote_entries = {
        "catalog entry"    = "${local.site}/catalog/remoteEntry.js"
        "catalog manifest" = "${local.site}/catalog/mf-manifest.json"
      }
      schedule              = "rate(1 minute)"
      alarm_severity        = "critical"
      duration_alarm_ms     = 10000
      alarm_success_percent = 100
    }
    # A client-side route must come back as the shell's page, not a 403 or 404.
    routes = {
      kind     = "heartbeat"
      urls     = ["${local.site}/catalog/item/42", "${local.site}/checkout"]
      schedule = "rate(5 minutes)"
    }
  }

  alarm_topic_arns    = var.alarm_topic_arns
  acknowledged_checks = ["artifacts_use_a_customer_key"]
}

output "site" {
  description = "What the canaries watch."
  value       = local.site
}

output "canaries" {
  description = "The canaries and their alarms."
  value       = module.synthetics.canaries
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = module.synthetics.verify_commands
}
