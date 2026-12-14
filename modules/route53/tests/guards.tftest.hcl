# Every validation, precondition and check, with the input that trips it.
# Mocked provider: every zone gets one ID, and no replacement is ever reported.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_resource "aws_route53_zone" {
    override_during = plan
    defaults = {
      zone_id             = "Z0MOCKZONE000000000001"
      arn                 = "arn:aws:route53:::hostedzone/Z0MOCKZONE000000000001"
      name_servers        = ["ns-1.awsdns-01.org", "ns-2.awsdns-02.co.uk", "ns-3.awsdns-03.com", "ns-4.awsdns-04.net"]
      primary_name_server = "ns-1.awsdns-01.org"
    }
  }
  mock_resource "aws_route53_health_check" {
    override_during = plan
    defaults = {
      id  = "11111111-2222-3333-4444-555555555555"
      arn = "arn:aws:route53:::healthcheck/11111111-2222-3333-4444-555555555555"
    }
  }
  mock_resource "aws_route53_key_signing_key" {
    override_during = plan
    defaults = {
      ds_record     = "12345 13 2 0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
      dnskey_record = "257 3 13 bW9jaw=="
      key_tag       = 12345
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    override_during = plan
    defaults = {
      arn = "arn:aws:logs:us-east-1:111122223333:log-group:/aws/route53/example.com"
    }
  }
  mock_resource "aws_route53_vpc_association_authorization" {
    override_during = plan
    defaults        = { vpc_region = "eu-west-2" }
  }
}

# Fully configured, so no advisory check fires: terraform test fails a run on
# any check it does not expect.
variables {
  name_prefix = "shop"

  zones = {
    root = {
      name             = "example.com"
      key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } }
    }
    shop = {
      name   = "shop.example.com"
      parent = "root"
      key_signing_keys = {
        ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" }
        ksk_b = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777", active = false }
      }
      tags = { Service = "shop" }
    }
    internal = {
      name               = "internal.example.com"
      vpc                = { vpc_id = "vpc-0a1b2c3d4e5f60718" }
      additional_vpcs    = { shared = { vpc_id = "vpc-0b1c2d3e4f5a60718", region = "eu-west-1" } }
      cross_account_vpcs = { payments = { vpc_id = "vpc-0c1d2e3f4a5b60718", region = "eu-west-2" } }
    }
  }

  existing_zones = { "example.net" = "Z0EXISTING00000000001" }

  records = {
    www  = { name = "www.shop.example.com", type = "CNAME", records = ["shop.example.com"] }
    apex = { name = "shop.example.com", type = "A", alias = { name = "shop-1.eu-west-2.elb.amazonaws.com", zone_id = "ZHURV8PSTC4K8", evaluate_target_health = true } }
    net  = { name = "api.example.net.", type = "CNAME", records = ["api.shop.example.com"], ttl = 60 }
    db   = { zone = "internal", name = "db", type = "CNAME", records = ["orders.cluster-abc.eu-west-2.rds.amazonaws.com"] }
    origin_primary = {
      name           = "origin.shop.example.com", type = "A", records = ["198.51.100.10"]
      set_identifier = "primary", failover = "PRIMARY", health_check = "web"
    }
    blue = { name = "api.shop.example.com", type = "CNAME", records = ["blue.shop.example.com"], set_identifier = "blue", weight = 90 }
  }

  acm_validation_records = [
    { domain = "shop.example.com", certificate = "site", name = "_a1.shop.example.com.", type = "CNAME", value = "_a2.acm-validations.aws." },
    { domain = "api.example.net", certificate = "api", name = "_b1.api.example.net.", type = "CNAME", value = "_b2.acm-validations.aws." },
    { domain = "shop.example.com", certificate = "regional", name = "_a1.shop.example.com.", type = "CNAME", value = "_a2.acm-validations.aws." },
  ]

  health_checks = {
    web = { type = "HTTPS", fqdn = "origin-a.shop.example.com", resource_path = "/health" }
    all = { type = "CALCULATED", children = ["web"], child_health_threshold = 1 }
  }

  query_logging = {
    kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/44444444-5555-6666-7777-888888888888"
  }

  alarm_actions = ["arn:aws:sns:us-east-1:111122223333:dns-alarms", "arn:aws:sns:us-east-1:111122223333:dns-pager"]

  tags = { CostCenter = "cc-1042", ManagedBy = "someone-else" }
}

run "the_baseline_plans_without_a_warning" {
  command = plan
}

# Validations: zones

run "a_zone_key_that_cannot_name_an_alarm_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      "bad key" = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_wildcard_zone_name_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "*.example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "vpc_associations_on_a_public_zone_are_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } }, additional_vpcs = { a = { vpc_id = "vpc-0a1b2c3d4e5f60718" } } }
    }
  }

  expect_failures = [var.zones]
}

run "dnssec_on_a_private_zone_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      internal = { name = "internal.example.com", vpc = { vpc_id = "vpc-0a1b2c3d4e5f60718" }, key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_malformed_vpc_id_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      internal = { name = "internal.example.com", vpc = { vpc_id = "my-vpc" } }
    }
  }

  expect_failures = [var.zones]
}

run "a_third_key_signing_key_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" }, ksk_b = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777" }, ksk_c = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/55555555-4444-5555-6666-777777777777" } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_ksk_name_route53_refuses_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { "ksk-a" = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_dnssec_key_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "two_ksks_on_one_kms_key_are_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" }, ksk_b = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "signing_with_every_ksk_inactive_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666", active = false } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_parent_that_is_not_a_superdomain_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root  = { name = "example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
      other = { name = "shop.example.org", parent = "root", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

run "a_comment_longer_than_route53_takes_is_rejected" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", comment = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [var.zones]
}

# Validations: other zone inputs and records

run "an_existing_zone_id_with_a_prefix_is_rejected" {
  command = plan

  variables {
    existing_zones = { "example.net" = "/hostedzone/Z0EXISTING00000000001" }
  }

  expect_failures = [var.existing_zones]
}

run "a_malformed_zone_id_is_rejected" {
  command = plan

  variables {
    zone_id = "example.com"
  }

  expect_failures = [var.zone_id]
}

run "a_lower_case_record_type_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "a", records = ["198.51.100.1"] }
    }
  }

  expect_failures = [var.records]
}

run "a_record_name_with_a_space_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "bad name.shop.example.com", type = "A", records = ["198.51.100.1"] }
    }
  }

  expect_failures = [var.records]
}

run "an_apex_record_without_a_zone_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "", type = "TXT", records = ["ok"] }
    }
  }

  expect_failures = [var.records]
}

run "a_record_with_both_alias_and_values_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], alias = { name = "a.example.com", zone_id = "ZHURV8PSTC4K8" } }
    }
  }

  expect_failures = [var.records]
}

run "an_alias_with_a_ttl_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", ttl = 60, alias = { name = "a.example.com", zone_id = "ZHURV8PSTC4K8" } }
    }
  }

  expect_failures = [var.records]
}

run "a_negative_ttl_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", ttl = -1, records = ["198.51.100.1"] }
    }
  }

  expect_failures = [var.records]
}

run "two_routing_policies_on_one_record_are_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a", weight = 10, failover = "PRIMARY" }
    }
  }

  expect_failures = [var.records]
}

run "a_set_identifier_without_a_routing_policy_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a" }
    }
  }

  expect_failures = [var.records]
}

run "a_weight_above_255_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a", weight = 300 }
    }
  }

  expect_failures = [var.records]
}

run "an_unknown_failover_role_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a", failover = "MAIN" }
    }
  }

  expect_failures = [var.records]
}

run "a_geoproximity_bias_out_of_range_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a", geoproximity = { aws_region = "eu-west-2", bias = 120 } }
    }
  }

  expect_failures = [var.records]
}

run "a_record_naming_an_unknown_zone_is_rejected" {
  command = plan

  variables {
    records = {
      x = { zone = "nope", name = "x", type = "A", records = ["198.51.100.1"] }
    }
  }

  expect_failures = [var.records]
}

run "a_record_naming_an_unknown_health_check_is_rejected" {
  command = plan

  variables {
    records = {
      x = { name = "x.shop.example.com", type = "A", records = ["198.51.100.1"], set_identifier = "a", failover = "PRIMARY", health_check = "nope" }
    }
  }

  expect_failures = [var.records]
}

run "a_negative_default_ttl_is_rejected" {
  command = plan

  variables {
    default_ttl = -1
  }

  expect_failures = [var.default_ttl]
}

run "an_acm_record_that_is_not_a_cname_is_rejected" {
  command = plan

  variables {
    acm_validation_records = [{ domain = "shop.example.com", certificate = "site", name = "_a1.shop.example.com.", type = "TXT", value = "x" }]
  }

  expect_failures = [var.acm_validation_records]
}

run "an_acm_domain_with_its_wildcard_is_rejected" {
  command = plan

  variables {
    acm_validation_records = [{ domain = "*.shop.example.com", certificate = "site", name = "_a1.shop.example.com.", type = "CNAME", value = "_a2.acm-validations.aws." }]
  }

  expect_failures = [var.acm_validation_records]
}

run "a_delegation_ttl_below_a_minute_is_rejected" {
  command = plan

  variables {
    delegation_ttl = 10
  }

  expect_failures = [var.delegation_ttl]
}

# Validations: health checks, logging, naming

run "a_health_check_key_that_cannot_name_an_alarm_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web       = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all       = { type = "CALCULATED", children = ["web"] }
      "bad key" = { type = "HTTPS", fqdn = "a.example.com" }
    }
  }

  expect_failures = [var.health_checks]
}

run "an_unknown_health_check_type_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "UDP", fqdn = "a.example.com" }
    }
  }

  expect_failures = [var.health_checks]
}

run "an_endpoint_check_without_an_endpoint_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "HTTP" }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_tcp_check_without_a_port_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "TCP", ip_address = "198.51.100.1" }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_search_string_on_a_plain_https_check_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "HTTPS", fqdn = "a.example.com", search_string = "ok" }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_request_interval_route53_does_not_offer_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "HTTPS", fqdn = "a.example.com", request_interval = 20 }
    }
  }

  expect_failures = [var.health_checks]
}

run "fewer_than_three_checker_regions_are_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "HTTPS", fqdn = "a.example.com", regions = ["us-east-1", "eu-west-1"] }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_calculated_check_without_children_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "CALCULATED" }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_calculated_check_with_an_unknown_child_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "CALCULATED", children = ["nope"] }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_metric_check_without_its_alarm_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "CLOUDWATCH_METRIC", cloudwatch_alarm_region = "eu-west-2" }
    }
  }

  expect_failures = [var.health_checks]
}

run "an_unknown_insufficient_data_status_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "CLOUDWATCH_METRIC", cloudwatch_alarm_name = "a", cloudwatch_alarm_region = "eu-west-2", insufficient_data_health_status = "Maybe" }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_port_above_65535_is_rejected" {
  command = plan

  variables {
    health_checks = {
      web = { type = "HTTPS", fqdn = "origin-a.shop.example.com" }
      all = { type = "CALCULATED", children = ["web"] }
      x   = { type = "HTTPS", fqdn = "a.example.com", port = 70000 }
    }
  }

  expect_failures = [var.health_checks]
}

run "a_retention_cloudwatch_refuses_is_rejected" {
  command = plan

  variables {
    query_logging = { retention_days = 2, kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" }
  }

  expect_failures = [var.query_logging]
}

run "a_log_key_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    query_logging = { kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/44444444-5555-6666-7777-888888888888" }
  }

  expect_failures = [var.query_logging]
}

run "a_resource_policy_name_with_a_space_is_rejected" {
  command = plan

  variables {
    query_logging = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666", resource_policy_name = "a b" }
  }

  expect_failures = [var.query_logging]
}

run "an_alarm_action_that_is_not_an_sns_arn_is_rejected" {
  command = plan

  variables {
    alarm_actions = ["arn:aws:sns:us-east-1:111122223333:dns-alarms", "dns-alarms"]
  }

  expect_failures = [var.alarm_actions]
}

run "more_than_five_alarm_actions_are_rejected" {
  command = plan

  variables {
    alarm_actions = [for i in range(6) : "arn:aws:sns:us-east-1:111122223333:dns-alarms-${i}"]
  }

  expect_failures = [var.alarm_actions]
}

run "a_name_prefix_with_a_space_is_rejected" {
  command = plan

  variables {
    name_prefix = "a b"
  }

  expect_failures = [var.name_prefix]
}

run "an_unknown_acknowledged_check_is_rejected" {
  command = plan

  variables {
    acknowledged_checks = ["no_such_check"]
  }

  expect_failures = [var.acknowledged_checks]
}

# Preconditions

run "a_record_matching_no_zone_fails_the_plan" {
  command = plan

  variables {
    records = {
      x = { name = "status.example.org", type = "TXT", records = ["ok"] }
    }
  }

  expect_failures = [aws_route53_record.this]
}

# Split horizon: the record must say which of the two zones it is for.
run "a_record_matching_a_public_and_a_private_zone_fails_the_plan" {
  command = plan

  variables {
    zones = {
      pub  = { name = "shop.example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
      priv = { name = "shop.example.com", vpc = { vpc_id = "vpc-0a1b2c3d4e5f60718" } }
    }
    records = {
      www = { name = "www.shop.example.com", type = "CNAME", records = ["shop.example.com"] }
    }
  }

  expect_failures = [aws_route53_record.this]
}

run "an_acm_record_matching_no_public_zone_fails_the_plan" {
  command = plan

  variables {
    acm_validation_records = [{ domain = "shop.example.org", certificate = "site", name = "_a1.shop.example.org.", type = "CNAME", value = "_a2.acm-validations.aws." }]
  }

  expect_failures = [aws_route53_record.acm_validation]
}

run "an_acm_record_matching_two_public_zones_of_one_name_fails_the_plan" {
  command = plan

  variables {
    records        = {}
    existing_zones = { "example.net" = "Z0EXISTING00000000001", "shop.example.com" = "Z0EXISTING00000000002" }
  }

  expect_failures = [aws_route53_record.acm_validation]
}

# Advisory checks

run "an_unlogged_public_zone_warns" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", query_logging = false, key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [check.public_zones_log_queries]
}

run "an_unsigned_public_zone_warns" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com" }
    }
  }

  expect_failures = [check.public_zones_are_dnssec_signed]
}

run "health_checks_without_alarm_actions_warn" {
  command = plan

  variables {
    alarm_actions = []
  }

  expect_failures = [check.failures_are_alarmed]
}

run "a_force_destroyed_zone_warns" {
  command = plan

  variables {
    records = {}
    zones = {
      root = { name = "example.com", force_destroy = true, key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
    }
  }

  expect_failures = [check.zones_keep_their_records]
}

run "query_logs_kept_forever_warn" {
  command = plan

  variables {
    query_logging = { retention_days = 0, kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" }
  }

  expect_failures = [check.query_log_retention_is_bounded]
}

run "an_acknowledged_check_is_silent_and_listed" {
  command = plan

  variables {
    alarm_actions       = []
    acknowledged_checks = ["failures_are_alarmed"]
  }

  assert {
    condition     = jsonencode(output.governance.acknowledged_checks) == jsonencode(["failures_are_alarmed"])
    error_message = "an acknowledged check is listed in governance."
  }
}
