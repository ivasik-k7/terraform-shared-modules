# One CloudFront certificate for the apex and www, validated in this account's
# public zone; the module puts it in us-east-1 and waits until it is ISSUED.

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

module "certificates" {
  source = "../.."

  certificates = {
    site = {
      domain_name               = "example.com"
      subject_alternative_names = ["www.example.com"]
      for_cloudfront            = true
    }
  }

  existing_zones = { "example.com" = var.zone_id }
}

output "certificate_arn" {
  value = module.certificates.certificates["site"].arn
}
