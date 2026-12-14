# One public zone with two records. Query logs go to a log group the module
# creates in us-east-1, kept 30 days.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

module "dns" {
  source = "../.."

  zones = {
    shop = { name = "shop.example.com" }
  }

  records = {
    www  = { name = "www.shop.example.com", type = "CNAME", records = ["shop.example.com"] }
    apex = { name = "shop.example.com", type = "TXT", records = ["v=spf1 -all"] }
  }

  tags = { CostCenter = "cc-1042" }

  # DNSSEC needs the parent to serve a DS record and a us-east-1 signing key;
  # see the complete example.
  acknowledged_checks = ["public_zones_are_dnssec_signed"]
}

output "name_servers" {
  description = "Give these to the parent zone's owner or the registrar."
  value       = module.dns.parent_zone_requirements["shop"].ns.records
}
