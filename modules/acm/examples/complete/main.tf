# Every input: CloudFront ECDSA wildcard, a regional certificate sharing its record,
# a delegated zone, an exportable certificate and a private one (README).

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
  description = "Public hosted zone of example.com in this account."
  type        = string
}

variable "app_zone_id" {
  description = "Public hosted zone of app.example.com, delegated from example.com, in this account."
  type        = string
}

variable "private_ca_arn" {
  description = "AWS Private CA in eu-west-2 that ACM may issue from."
  type        = string
}

module "certificates" {
  source = "../.."

  certificates = {
    cdn = {
      domain_name               = "example.com"
      subject_alternative_names = ["*.example.com"]
      key_algorithm             = "EC_prime256v1"
      for_cloudfront            = true
      tags                      = { Service = "mfe-shell" }
    }
    api = {
      domain_name = "api.example.com"
      # example.com's record is the cdn certificate's: written once.
      subject_alternative_names = ["example.com"]
    }
    app = {
      domain_name               = "app.example.com"
      subject_alternative_names = ["*.app.example.com"]
      region                    = "eu-west-1"
    }
    partner = {
      domain_name = "partner.example.com"
      exportable  = true
    }
    internal = {
      domain_name               = "orders.internal.example"
      certificate_authority_arn = var.private_ca_arn
    }
  }

  # app.example.com's names go to the delegated zone: the longest suffix wins.
  existing_zones = {
    "example.com"     = var.zone_id
    "app.example.com" = var.app_zone_id
  }

  tags                = { CostCentre = "cc-1042", Owner = "web-platform" }
  acknowledged_checks = ["private_keys_stay_in_aws"]
}

output "certificates" {
  value = module.certificates.certificates
}

output "governance" {
  value = module.certificates.governance
}

output "deployer_requirements" {
  value = module.certificates.deployer_requirements
}

output "verify_commands" {
  value = module.certificates.verify_commands
}
