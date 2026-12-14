# One app monitor for a shell on shop.example.com: 10% of sessions, a guest-only
# identity pool, and the default alarms to the warning and high topics.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

module "rum" {
  source = "../.."

  name    = "shop"
  domains = ["shop.example.com"]

  alarm_topic_arns = {
    warning = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high    = "arn:aws:sns:eu-west-2:111122223333:signals-high"
  }
}

output "web_client_config" {
  description = "For the shell's build: new AwsRum(application_id, application_version, region, config)."
  value       = module.rum.web_client_config
}

output "csp_sources" {
  description = "Origins to add to the site's Content-Security-Policy."
  value       = module.rum.csp_sources
}
