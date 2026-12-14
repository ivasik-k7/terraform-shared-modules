# The smallest useful call: a single-page app from one S3 bucket on *.cloudfront.net. The bucket
# policy needs output.origin_bucket_policy_requirements (modules/s3: cloudfront_distribution_arns).

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "bucket_name" {
  description = "The bucket that holds the built app, in eu-west-2."
  type        = string
  default     = "spa-basic-example"
}

module "cdn" {
  source = "../.."

  name    = "spa-basic"
  origins = { site = { type = "s3", bucket_name = var.bucket_name } }

  behaviors = {
    app = { path_pattern = "*", target_origin = "site", spa_index = "index.html" }
  }

  # No custom domain and no WAF in the smallest call; both are decisions,
  # recorded in output.governance.acknowledged_checks.
  acknowledged_checks = ["web_acl_is_attached", "viewer_tls_floor_is_enforced"]
}

output "url" {
  description = "Where the app is served."
  value       = "https://${module.cdn.distribution.domain_name}/"
}

output "bucket_policy_statement" {
  description = "Add this statement to the bucket's policy."
  value       = module.cdn.origin_bucket_policy_requirements
}
