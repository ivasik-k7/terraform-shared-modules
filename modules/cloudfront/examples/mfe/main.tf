# The whole MFE edge: shell and two remotes released through a key value store,
# watched by RUM and canaries that report to the severity topics; see README.md.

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

variable "domain" {
  description = "The site's domain, in a Route 53 public hosted zone of this account."
  type        = string
  default     = "shop.example.com"
}

variable "zone_id" {
  description = "Hosted zone ID of the parent domain (example.com)."
  type        = string
  default     = "Z0123456789ABCDEFGHIJ"
}

variable "frontends_key_arn" {
  description = "Customer managed key for the frontends bucket, in eu-west-2."
  type        = string
  default     = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555"
}

variable "log_bucket" {
  description = "Bucket for S3 server access logs, in eu-west-2."
  type        = string
  default     = "shop-access-logs-111122223333-eu-west-2"
}

locals {
  # Built here, not read from module.frontends: the bucket policy needs the
  # distribution ARN, so the distribution must not need the bucket's outputs.
  bucket_name = "shop-frontends-111122223333"
}

# The viewer certificate, in us-east-1, validated in the zone and waited for.
module "certificate" {
  source = "../../../acm"

  certificates = {
    site = { domain_name = var.domain, for_cloudfront = true }
  }
  existing_zones = { "example.com" = var.zone_id }
}

# A CloudFront web ACL logs to us-east-1, to a group named aws-waf-logs-*.
# https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html
resource "aws_cloudwatch_log_group" "waf" {
  region            = "us-east-1"
  name              = "aws-waf-logs-shop-edge"
  retention_in_days = 30
}

module "waf" {
  source = "../../../wafv2"

  name = "shop-edge"
  logging = {
    enabled         = true
    destination_arn = aws_cloudwatch_log_group.waf.arn
  }
}

module "frontends" {
  source = "../../../s3"

  name                         = local.bucket_name
  name_suffix                  = "none"
  kms_key_arn                  = var.frontends_key_arn
  access_logging               = { target_bucket = var.log_bucket }
  cloudfront_distribution_arns = [module.cdn.distribution.arn]
}

# INFO, WARNING, HIGH and CRITICAL topics; RUM and the canaries alarm into them.
module "signals" {
  source = "../../../keel-signals"

  name = "shop"
}

# RUM takes the domain, not the distribution, so the distribution can take its
# CSP sources without a cycle.
module "rum" {
  source = "../../../rum"

  name             = "shop"
  domains          = [var.domain]
  pages            = { favorite = ["/", "/catalog", "/checkout"] }
  alarm_topic_arns = module.signals.topic_arns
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
  source = "../.."

  name = "shop"

  origins = {
    frontends = { type = "s3", bucket_name = local.bucket_name, kms_key_arn = var.frontends_key_arn }
    shell     = { type = "s3", bucket_name = local.bucket_name, origin_path = "/shell", kms_key_arn = var.frontends_key_arn }
  }

  behaviors = {
    # Client-side routes anywhere get the shell's index; its own assets are
    # versioned by the build (publicPath /<version>/).
    shell = {
      path_pattern  = "*"
      target_origin = "shell"
      spa_index     = "index.html"
      release_key   = "shell"
    }
    # Remotes: the shell loads /catalog/remoteEntry.js; the router serves the
    # active version's file, built with publicPath /catalog/<version>/.
    catalog = {
      order                   = 10
      path_pattern            = "/catalog/*"
      target_origin           = "frontends"
      release_key             = "catalog"
      entry_points            = ["remoteEntry.js", "mf-manifest.json"]
      response_headers_policy = "security_cors"
    }
    checkout = {
      order                   = 20
      path_pattern            = "/checkout/*"
      target_origin           = "frontends"
      release_key             = "checkout"
      entry_points            = ["remoteEntry.js", "mf-manifest.json"]
      response_headers_policy = "security_cors"
    }
  }

  # First apply only; afterwards each pipeline owns its key.
  release_versions = { shell = "v1", catalog = "v1", checkout = "v1" }

  cors_allowed_origins = ["https://${var.domain}"]
  security_headers     = { content_security_policy = local.csp }

  aliases             = [var.domain]
  certificate_arn     = module.certificate.certificates["site"].arn
  certificate_domains = module.certificate.certificates["site"].subject_alternative_names
  web_acl_arn         = module.waf.web_acl_arn

  alarms = { enabled = true }
}

module "dns" {
  source = "../../../route53"

  existing_zones = { "example.com" = var.zone_id }
  records        = module.cdn.alias_records
}

# The shell must render and every remote entry must answer with JavaScript.
module "synthetics" {
  source = "../../../synthetics"

  name = "shop"
  canaries = {
    shell = {
      kind           = "mfe"
      shell_url      = "https://${var.domain}/"
      shell_selector = "#root"
      remote_entries = {
        "catalog entry"  = "https://${var.domain}/catalog/remoteEntry.js"
        "checkout entry" = "https://${var.domain}/checkout/remoteEntry.js"
      }
      schedule       = "rate(5 minutes)"
      alarm_severity = "critical"
    }
  }
  alarm_topic_arns    = module.signals.topic_arns
  acknowledged_checks = ["artifacts_use_a_customer_key"]
}

output "url" {
  description = "The site."
  value       = "https://${var.domain}/"
}

output "pipelines" {
  description = "One entry per micro-frontend: attach iam_policy to its CI role; it uploads under prefix and releases by writing release_key."
  value       = module.cdn.deployment_policy
}

output "kms_key_policy_requirements" {
  description = "For the frontends key owner: CloudFront reads through origin access control."
  value       = module.cdn.kms_key_policy_requirements
}

output "rum_web_client_config" {
  description = "For the shell's build: new AwsRum(application_id, application_version, region, config)."
  value       = module.rum.web_client_config
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = merge(module.cdn.verify_commands, module.rum.verify_commands, module.synthetics.verify_commands)
}
