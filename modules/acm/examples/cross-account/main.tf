# The application account's half: no existing_zones, so nothing is written or
# awaited; validation_records goes to the DNS account's workspace (dns-account/).

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

module "certificates" {
  source = "../.."

  certificates = {
    shell = {
      domain_name               = "shop.example.com"
      subject_alternative_names = ["*.shop.example.com"]
      for_cloudfront            = true
    }
    api = {
      domain_name = "api.shop.example.com"
    }
  }
}

# Re-exported for the DNS account's workspace (tfe_outputs, or a run trigger).
output "validation_records" {
  value = module.certificates.validation_records
}

output "certificates" {
  value = module.certificates.certificates
}
