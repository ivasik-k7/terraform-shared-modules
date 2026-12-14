# The DNS account's half: writes the application account's validation records,
# read from its workspace with tfe_outputs, into the zone it owns.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "zone_id" {
  description = "Public hosted zone of shop.example.com in this account."
  type        = string
}

variable "acm_validation_records" {
  description = "validation_records from the application account's acm module, unchanged."
  type = list(object({
    domain      = string
    certificate = string
    name        = string
    type        = string
    value       = string
  }))
}

module "dns" {
  source = "../../../../route53"

  existing_zones         = { "shop.example.com" = var.zone_id }
  acm_validation_records = var.acm_validation_records
}
