# Every input set: release-routed micro-frontends, hashed assets, an ALB API, a VPC origin, S3
# failover, a custom domain, WAF, geo restriction, Parquet logs to S3, metrics and alarms.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "certificate_arn" {
  description = "ACM certificate in us-east-1 covering www.example.com and *.example.com."
  type        = string
  default     = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
}

variable "web_acl_arn" {
  description = "WAFv2 web ACL with CLOUDFRONT scope."
  type        = string
  default     = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/edge/11111111-2222-3333-4444-555555555555"
}

variable "assets_key_arn" {
  description = "Key the assets bucket encrypts objects with."
  type        = string
  default     = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555"
}

variable "log_bucket_key_arn" {
  description = "Key the log bucket encrypts objects with."
  type        = string
  default     = "arn:aws:kms:eu-west-2:111122223333:key/66666666-7777-8888-9999-000000000000"
}

variable "alarm_topic_arn" {
  description = "SNS topic in us-east-1 for alarms."
  type        = string
  default     = "arn:aws:sns:us-east-1:111122223333:edge-alarms"
}

variable "security_headers_function_arn" {
  description = "A CloudFront function of your own, run on viewer responses of the API."
  type        = string
  default     = "arn:aws:cloudfront::111122223333:function/api-response-headers"
}

variable "api_origin_secret" {
  description = "Value of the header the ALB requires, so that only this distribution reaches it. From a secret store, never a literal."
  type        = string
  sensitive   = true
}

module "cdn" {
  source = "../.."

  name    = "shop-edge"
  comment = "Shop: shell, catalog micro-frontend, API"
  enabled = true
  tags    = { CostCentre = "cc-1234", Service = "shop" }

  origins = {
    assets = {
      type          = "s3"
      bucket_name   = "shop-frontends-111122223333-eu-west-2"
      bucket_region = "eu-west-2"
      kms_key_arn   = var.assets_key_arn
    }
    shell = {
      type        = "s3"
      bucket_name = "shop-frontends-111122223333-eu-west-2"
      origin_path = "/shell"
      kms_key_arn = var.assets_key_arn
    }
    media_primary = { type = "s3", bucket_name = "shop-media-111122223333-eu-west-2" }
    media_replica = { type = "s3", bucket_name = "shop-media-111122223333-eu-west-1", bucket_region = "eu-west-1" }
    api = {
      type                 = "custom"
      domain_name          = "api-origin.example.com"
      protocol_policy      = "https-only"
      read_timeout         = 60
      keepalive_timeout    = 30
      connection_attempts  = 2
      connection_timeout   = 5
      origin_shield_region = "eu-west-2"
    }
    internal = {
      type                        = "vpc"
      domain_name                 = "internal-alb-123.eu-west-2.elb.amazonaws.com"
      vpc_origin_id               = "vo_0123456789abcdef"
      vpc_origin_owner_account_id = "444455556666"
      https_port                  = 443
      http_port                   = 80
    }
  }

  origin_custom_headers = {
    api = { "X-Origin-Verify" = var.api_origin_secret }
  }

  origin_groups = {
    media = { primary = "media_primary", secondary = "media_replica", status_codes = [500, 502, 503, 504, 403] }
  }

  behaviors = {
    shell = {
      path_pattern  = "*"
      target_origin = "shell"
      cache_policy  = "origin_controlled"
      spa_index     = "index.html"
      release_key   = "shell"
    }
    catalog = {
      order                   = 10
      path_pattern            = "/catalog/*"
      target_origin           = "assets"
      cache_policy            = "origin_controlled"
      response_headers_policy = "security_cors"
      allowed_methods         = ["GET", "HEAD", "OPTIONS"]
      cached_methods          = ["GET", "HEAD", "OPTIONS"]
      release_key             = "catalog"
      entry_points            = ["remoteEntry.js", "mf-manifest.json"]
    }
    shared_assets = {
      order         = 20
      path_pattern  = "/assets/*"
      target_origin = "assets"
      cache_policy  = "immutable"
    }
    api = {
      order                   = 30
      path_pattern            = "/api/*"
      target_origin           = "api"
      cache_policy            = "CachingDisabled"
      origin_request_policy   = "AllViewerExceptHostHeader"
      response_headers_policy = "SecurityHeadersPolicy"
      allowed_methods         = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      viewer_protocol_policy  = "https-only"
      compress                = false
      function_associations   = { "viewer-response" = var.security_headers_function_arn }
    }
    internal = {
      order         = 40
      path_pattern  = "/internal/*"
      target_origin = "internal"
      cache_policy  = "CachingDisabled"
    }
    media = {
      order         = 50
      path_pattern  = "/media/*"
      target_origin = "media"
      cache_policy  = "CachingOptimized"
    }
  }

  # CI owns these values after the first apply.
  release_versions = { shell = "2026.12.14-1", catalog = "v42" }

  security_headers = {
    hsts_max_age_seconds    = 63072000
    hsts_include_subdomains = true
    hsts_preload            = false
    frame_options           = "DENY"
    referrer_policy         = "strict-origin-when-cross-origin"
    content_security_policy = "default-src 'self'; script-src 'self' https://static.example.com; frame-ancestors 'none'; object-src 'none'"
  }
  cors_allowed_origins = ["https://www.example.com", "https://partner.example.com"]

  aliases                  = ["www.example.com", "shop.example.com"]
  certificate_arn          = var.certificate_arn
  certificate_domains      = ["example.com", "*.example.com"]
  minimum_protocol_version = "TLSv1.2_2021"
  http_version             = "http2and3"
  ipv6_enabled             = true
  price_class              = "PriceClass_100"
  geo_restriction          = { type = "blacklist", locations = ["KP", "IR"] }
  web_acl_arn              = var.web_acl_arn
  default_root_object      = "index.html"

  retain_on_delete    = true
  wait_for_deployment = true

  logging = {
    destination        = "s3"
    bucket_arn         = "arn:aws:s3:::shop-edge-logs-111122223333"
    prefix             = "cloudfront/shop-edge"
    suffix_path        = "{DistributionId}/{yyyy}/{MM}/{dd}/{HH}"
    bucket_kms_key_arn = var.log_bucket_key_arn
    output_format      = "parquet"
    record_fields      = ["date", "time", "x-edge-location", "c-ip", "cs-method", "cs-uri-stem", "sc-status", "time-taken", "x-edge-result-type", "cache-behavior-path-pattern"]
  }

  additional_metrics = true
  alarms = {
    enabled               = true
    actions               = [var.alarm_topic_arn]
    five_xx_rate_percent  = 1
    four_xx_rate_percent  = 10
    origin_latency_p90_ms = 1500
    period_seconds        = 60
    evaluation_periods    = 5
    datapoints_to_alarm   = 3
  }

  acknowledged_checks = []
}

output "distribution" {
  description = "id, arn, domain_name, hosted_zone_id."
  value       = module.cdn.distribution
}

output "alias_records" {
  description = "A and AAAA alias records for the DNS owner."
  value       = module.cdn.alias_records
}

output "deployment_policy" {
  description = "Per micro-frontend pipeline: its IAM policy, bucket prefix and release key."
  value       = module.cdn.deployment_policy
}

output "bucket_policy_requirements" {
  description = "For the bucket owners: origin reads and log delivery."
  value = {
    origins = module.cdn.origin_bucket_policy_requirements
    logs    = module.cdn.log_bucket_policy_requirements
  }
}

output "kms_key_policy_requirements" {
  description = "For the key owners, in contract v2."
  value       = module.cdn.kms_key_policy_requirements
}

output "deployer_requirements" {
  description = "For the HCP Terraform workspace role."
  value       = module.cdn.deployer_requirements
}

output "governance" {
  description = "The posture, for change review."
  value       = module.cdn.governance
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = module.cdn.verify_commands
}

output "policy_ids" {
  description = "Resolved policy IDs per behavior."
  value       = module.cdn.policy_ids
}

output "key_value_store" {
  description = "The release store."
  value       = module.cdn.key_value_store
}

output "router_function_arn" {
  description = "The router function."
  value       = module.cdn.router_function_arn
}

output "access_log_group_name" {
  description = "Null here: logs go to S3."
  value       = module.cdn.access_log_group_name
}
