# Every input: signed zones and delegation, a shared private zone, every routing
# policy, health checks with alarms, ACM validation, keyed query logs (README).

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "dnssec_key_arn" {
  description = "ECC_NIST_P256 SIGN_VERIFY key in us-east-1; its policy follows output.kms_key_policy_requirements."
  type        = string
  default     = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666"
}

variable "dnssec_next_key_arn" {
  description = "The key of the next KSK, added inactive ahead of a rotation."
  type        = string
  default     = "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777"
}

variable "logs_key_arn" {
  description = "Symmetric key in us-east-1 for the query log groups."
  type        = string
  default     = "arn:aws:kms:us-east-1:111122223333:key/44444444-5555-6666-7777-888888888888"
}

variable "alarm_topic_arn" {
  description = "SNS topic in us-east-1 for the alarms."
  type        = string
  default     = "arn:aws:sns:us-east-1:111122223333:dns-alarms"
}

variable "alb" {
  description = "An Application Load Balancer the apex aliases (dns_name, zone_id)."
  type        = object({ dns_name = string, zone_id = string })
  default     = { dns_name = "shop-123456789.eu-west-2.elb.amazonaws.com", zone_id = "ZHURV8PSTC4K8" }
}

variable "acm_validation_records" {
  description = "modules/acm's validation_records, from the certificate's workspace."
  type = list(object({
    domain      = string
    certificate = string
    name        = string
    type        = string
    value       = string
  }))
  default = [
    { domain = "shop.example.com", certificate = "site", name = "_0123456789abcdef.shop.example.com.", type = "CNAME", value = "_fedcba9876543210.acm-validations.aws." },
    { domain = "api.example.net", certificate = "api", name = "_1123456789abcdef.api.example.net.", type = "CNAME", value = "_aedcba9876543210.acm-validations.aws." },
  ]
}

module "dns" {
  source = "../.."

  name_prefix = "shop"

  zones = {
    root = {
      name             = "example.com"
      comment          = "Public apex zone"
      key_signing_keys = { ksk_2026 = { kms_key_arn = var.dnssec_key_arn } }
    }
    shop = {
      name   = "shop.example.com"
      parent = "root"
      key_signing_keys = {
        ksk_2026 = { kms_key_arn = var.dnssec_key_arn }
        ksk_2027 = { kms_key_arn = var.dnssec_next_key_arn, active = false }
      }
      tags = { Service = "shop" }
    }
    internal = {
      name            = "internal.example.com"
      vpc             = { vpc_id = "vpc-0a1b2c3d4e5f60718" }
      additional_vpcs = { shared = { vpc_id = "vpc-0b1c2d3e4f5a60718", region = "eu-west-1" } }
      cross_account_vpcs = {
        payments = { vpc_id = "vpc-0c1d2e3f4a5b60718", region = "eu-west-2" }
      }
    }
  }

  existing_zones = { "example.net" = "Z0123456789ABCDEFGHIJ" }
  zone_id        = "Z0987654321ABCDEFGHIJ"

  default_ttl = 300

  records = {
    apex = {
      name  = "shop.example.com"
      type  = "A"
      alias = { name = var.alb.dns_name, zone_id = var.alb.zone_id, evaluate_target_health = true }
    }
    api_blue  = { name = "api.shop.example.com", type = "CNAME", records = ["blue.shop.example.com"], set_identifier = "blue", weight = 90 }
    api_green = { name = "api.shop.example.com", type = "CNAME", records = ["green.shop.example.com"], set_identifier = "green", weight = 10 }
    origin_primary = {
      name           = "origin.shop.example.com", type = "A", records = ["198.51.100.10"], ttl = 60
      set_identifier = "primary", failover = "PRIMARY", health_check = "origin_primary"
    }
    origin_secondary = {
      name           = "origin.shop.example.com", type = "A", records = ["198.51.100.20"], ttl = 60
      set_identifier = "secondary", failover = "SECONDARY", health_check = "origin_secondary"
    }
    edge_london  = { name = "edge.shop.example.com", type = "A", records = ["203.0.113.10"], set_identifier = "london", latency_region = "eu-west-2" }
    edge_virgin  = { name = "edge.shop.example.com", type = "A", records = ["203.0.113.20"], set_identifier = "virginia", latency_region = "us-east-1" }
    eu_visitors  = { name = "geo.shop.example.com", type = "A", records = ["203.0.113.30"], set_identifier = "eu", geolocation = { continent = "EU" } }
    all_visitors = { name = "geo.shop.example.com", type = "A", records = ["203.0.113.40"], set_identifier = "default", geolocation = { country = "*" } }
    pool_a       = { name = "pool.shop.example.com", type = "A", records = ["203.0.113.50"], set_identifier = "a", multivalue_answer = true }
    near = {
      name         = "near.shop.example.com", type = "A", records = ["203.0.113.60"], set_identifier = "london"
      geoproximity = { aws_region = "eu-west-2", bias = 10 }
    }
    caa      = { zone = "root", name = "", type = "CAA", records = ["0 issue \"amazon.com\""] }
    db       = { zone = "internal", name = "db", type = "CNAME", records = ["orders.cluster-abc.eu-west-2.rds.amazonaws.com"] }
    net_api  = { name = "api.example.net", type = "CNAME", records = ["api.shop.example.com"] }
    fallback = { name = "status.example.org", type = "TXT", records = ["ok"], allow_overwrite = true }
  }

  acm_validation_records = var.acm_validation_records
  delegation_ttl         = 3600

  health_checks = {
    origin_primary   = { type = "HTTPS", fqdn = "origin-a.shop.example.com", resource_path = "/health", regions = ["eu-west-1", "us-east-1", "us-west-2"] }
    origin_secondary = { type = "HTTPS_STR_MATCH", fqdn = "origin-b.shop.example.com", resource_path = "/health", search_string = "ok" }
    smtp             = { type = "TCP", ip_address = "198.51.100.25", port = 25, request_interval = 10, failure_threshold = 2 }
    queue_depth      = { type = "CLOUDWATCH_METRIC", cloudwatch_alarm_name = "orders-queue-depth", cloudwatch_alarm_region = "eu-west-2", insufficient_data_health_status = "LastKnownStatus" }
    origins          = { type = "CALCULATED", children = ["origin_primary", "origin_secondary"], child_health_threshold = 1 }
  }

  query_logging = {
    retention_days = 90
    kms_key_arn    = var.logs_key_arn
  }

  alarm_actions = [var.alarm_topic_arn]

  tags = { CostCenter = "cc-1042", Environment = "prod" }
}

output "kms_key_policy_requirements" {
  description = "For the key owners: the DNSSEC keys and the log key."
  value       = module.dns.kms_key_policy_requirements
}

output "parent_zone_requirements" {
  description = "For the registrar of example.com: NS and DS."
  value       = module.dns.parent_zone_requirements
}

output "vpc_association_requirements" {
  description = "For the payments account: the association to run."
  value       = module.dns.vpc_association_requirements
}

output "verify_commands" {
  description = "Run from CloudShell after the apply."
  value       = module.dns.verify_commands
}
