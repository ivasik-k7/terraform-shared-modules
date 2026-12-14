# The smallest useful call: one heartbeat canary on a site's home page every
# five minutes, alarming to a severity topic when it fails.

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

variable "site_url" {
  description = "The page to watch."
  type        = string
  default     = "https://www.example.com/"
}

variable "alarm_topic_arns" {
  description = "Severity topics, for example module.signals.topic_arns from keel-signals."
  type        = map(string)
  default = {
    warning = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high    = "arn:aws:sns:eu-west-2:111122223333:signals-high"
  }
}

module "synthetics" {
  source = "../.."

  name             = "shop"
  canaries         = { home = { kind = "heartbeat", urls = [var.site_url] } }
  alarm_topic_arns = var.alarm_topic_arns

  # Artifacts with SSE-S3 in the smallest call; a decision, recorded in output.governance.
  acknowledged_checks = ["artifacts_use_a_customer_key"]
}

output "canaries" {
  description = "The canary, its role, artifacts and alarm."
  value       = module.synthetics.canaries
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = module.synthetics.verify_commands
}
