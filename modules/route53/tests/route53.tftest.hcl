# Properties of the module, one run each. Mocked provider: no replacement is ever
# reported, and every zone gets one ID, so placement is asserted on governance.records.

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

# Zones

run "public_and_private_zones_are_separate_resources_and_a_private_zone_keeps_its_first_vpc" {
  command = plan

  assert {
    condition = alltrue([
      keys(aws_route53_zone.public) == ["root", "shop"],
      keys(aws_route53_zone.private) == ["internal"],
      one(aws_route53_zone.private["internal"].vpc).vpc_id == "vpc-0a1b2c3d4e5f60718",
      !aws_route53_zone.public["root"].force_destroy,
    ])
    error_message = "a zone with vpc is private and created with that VPC; the others are public; force_destroy is off."
  }
}

run "other_vpcs_are_associated_and_other_accounts_vpcs_authorized" {
  command = plan

  assert {
    condition = alltrue([
      keys(aws_route53_zone_association.this) == ["internal/shared"],
      aws_route53_zone_association.this["internal/shared"].vpc_id == "vpc-0b1c2d3e4f5a60718",
      aws_route53_zone_association.this["internal/shared"].vpc_region == "eu-west-1",
      keys(aws_route53_vpc_association_authorization.this) == ["internal/payments"],
      aws_route53_vpc_association_authorization.this["internal/payments"].vpc_id == "vpc-0c1d2e3f4a5b60718",
    ])
    error_message = "additional_vpcs become associations here; cross_account_vpcs become authorizations."
  }

  assert {
    condition = alltrue([
      output.vpc_association_requirements["internal/payments"].vpc_id == "vpc-0c1d2e3f4a5b60718",
      strcontains(output.vpc_association_requirements["internal/payments"].cli, "associate-vpc-with-hosted-zone --hosted-zone-id Z0MOCKZONE000000000001"),
      strcontains(output.vpc_association_requirements["internal/payments"].terraform, "resource \"aws_route53_zone_association\" \"internal_payments\""),
    ])
    error_message = "the VPC owner gets the command and the resource that finish the association."
  }
}

run "module_tags_are_applied_last" {
  command = plan

  assert {
    condition = alltrue([
      aws_route53_zone.public["shop"].tags["ManagedBy"] == "Terraform",
      aws_route53_zone.public["shop"].tags["Module"] == "route53",
      aws_route53_zone.public["shop"].tags["Service"] == "shop",
      aws_route53_zone.public["shop"].tags["CostCenter"] == "cc-1042",
      aws_route53_health_check.this["web"].tags["Name"] == "shop-web",
      aws_cloudwatch_log_group.query["root"].tags["ManagedBy"] == "Terraform",
    ])
    error_message = "a caller cannot override ManagedBy or Module; zone tags add to var.tags; a health check is named by its key."
  }
}

# Records

run "a_record_goes_to_the_zone_with_the_longest_matching_name" {
  command = plan

  assert {
    condition = output.governance.records == {
      www            = "zone:shop"
      apex           = "zone:shop"
      net            = "existing:example.net"
      db             = "zone:internal"
      origin_primary = "zone:shop"
      blue           = "zone:shop"
    }
    error_message = "www.shop.example.com goes to shop.example.com, not example.com; api.example.net. to the existing zone; db to the zone it names."
  }

  assert {
    condition     = aws_route53_record.this["net"].zone_id == "Z0EXISTING00000000001"
    error_message = "an existing zone's ID is used as given."
  }
}

run "a_name_no_zone_matches_falls_back_to_zone_id" {
  command = plan

  variables {
    zone_id = "Z0FALLBACK00000000001"
    records = {
      other = { name = "status.example.org", type = "TXT", records = ["ok"] }
    }
  }

  assert {
    condition     = aws_route53_record.this["other"].zone_id == "Z0FALLBACK00000000001"
    error_message = "a record matching no zone by name goes to zone_id."
  }
}

run "cloudfront_alias_records_compose_unchanged" {
  command = plan

  variables {
    records = {
      "shop.example.com/A"    = { name = "shop.example.com", type = "A", alias = { name = "d111111abcdef8.cloudfront.net", zone_id = "Z2FDTNDATAQYW2", evaluate_target_health = false } }
      "shop.example.com/AAAA" = { name = "shop.example.com", type = "AAAA", alias = { name = "d111111abcdef8.cloudfront.net", zone_id = "Z2FDTNDATAQYW2", evaluate_target_health = false } }
    }
  }

  assert {
    condition = alltrue([
      aws_route53_record.this["shop.example.com/A"].type == "A",
      aws_route53_record.this["shop.example.com/AAAA"].type == "AAAA",
      one(aws_route53_record.this["shop.example.com/A"].alias).zone_id == "Z2FDTNDATAQYW2",
      !one(aws_route53_record.this["shop.example.com/A"].alias).evaluate_target_health,
      aws_route53_record.this["shop.example.com/A"].ttl == null,
      output.governance.records["shop.example.com/A"] == "zone:shop",
    ])
    error_message = "modules/cloudfront's alias_records map is a records value as it is: keys with a slash, alias without ttl."
  }
}

run "value_records_get_the_default_ttl_and_alias_records_none" {
  command = plan

  assert {
    condition = alltrue([
      aws_route53_record.this["www"].ttl == 300,
      aws_route53_record.this["net"].ttl == 60,
      aws_route53_record.this["apex"].ttl == null,
      aws_route53_record.this["apex"].records == null,
      one(aws_route53_record.this["apex"].alias).evaluate_target_health,
    ])
    error_message = "default_ttl fills a record's missing ttl; an alias has neither ttl nor records."
  }
}

run "routing_policies_render_and_a_health_check_key_becomes_its_id" {
  command = plan

  assert {
    condition = alltrue([
      one(aws_route53_record.this["origin_primary"].failover_routing_policy).type == "PRIMARY",
      aws_route53_record.this["origin_primary"].set_identifier == "primary",
      aws_route53_record.this["origin_primary"].health_check_id == "11111111-2222-3333-4444-555555555555",
      one(aws_route53_record.this["blue"].weighted_routing_policy).weight == 90,
      length(aws_route53_record.this["blue"].failover_routing_policy) == 0,
      aws_route53_record.this["www"].set_identifier == null,
    ])
    error_message = "each routing field renders its policy block, set_identifier goes with it, and health_check names a check of this module."
  }
}

# ACM validation, delegation, DNSSEC

run "acm_validation_records_are_keyed_by_domain_once_and_may_overwrite" {
  command = plan

  assert {
    condition = alltrue([
      keys(aws_route53_record.acm_validation) == ["api.example.net", "shop.example.com"],
      aws_route53_record.acm_validation["shop.example.com"].allow_overwrite,
      aws_route53_record.acm_validation["shop.example.com"].ttl == 300,
      aws_route53_record.acm_validation["shop.example.com"].records == toset(["_a2.acm-validations.aws."]),
      aws_route53_record.acm_validation["api.example.net"].zone_id == "Z0EXISTING00000000001",
      output.governance.acm_validation == { "api.example.net" = "existing:example.net", "shop.example.com" = "zone:shop" },
    ])
    error_message = "one CNAME per domain, even when two certificates list it, in the public zone the domain falls in, with allow_overwrite."
  }
}

run "acm_validation_ignores_a_private_zone_of_the_same_name" {
  command = plan

  variables {
    zones = {
      public  = { name = "shop.example.com", key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } } }
      private = { name = "shop.example.com", vpc = { vpc_id = "vpc-0a1b2c3d4e5f60718" } }
    }
    records = {}
  }

  assert {
    condition     = output.governance.acm_validation["shop.example.com"] == "zone:public"
    error_message = "ACM validates through public DNS: a split-horizon private zone is not a candidate."
  }
}

run "a_subzone_is_delegated_with_ns_and_ds_in_its_parent" {
  command = plan

  assert {
    condition = alltrue([
      keys(aws_route53_record.delegation) == ["shop"],
      aws_route53_record.delegation["shop"].type == "NS",
      aws_route53_record.delegation["shop"].name == "shop.example.com",
      aws_route53_record.delegation["shop"].ttl == 3600,
      aws_route53_record.delegation["shop"].records == toset(["ns-1.awsdns-01.org", "ns-2.awsdns-02.co.uk", "ns-3.awsdns-03.com", "ns-4.awsdns-04.net"]),
      keys(aws_route53_record.ds) == ["shop"],
      aws_route53_record.ds["shop"].records == toset(["12345 13 2 0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"]),
    ])
    error_message = "the parent gets the subzone's NS records and one DS record per active KSK; the inactive KSK has none."
  }

  assert {
    condition = alltrue([
      keys(output.parent_zone_requirements) == ["root"],
      output.parent_zone_requirements["root"].ns.type == "NS",
      length(output.parent_zone_requirements["root"].ds.records) == 1,
    ])
    error_message = "a zone without parent tells its parent's owner what to publish, DS included when signing."
  }
}

run "dnssec_signs_with_the_active_ksk_and_keeps_the_next_one_inactive" {
  command = plan

  assert {
    condition = alltrue([
      aws_route53_key_signing_key.this["shop/ksk_a"].status == "ACTIVE",
      aws_route53_key_signing_key.this["shop/ksk_b"].status == "INACTIVE",
      aws_route53_key_signing_key.this["shop/ksk_a"].name == "ksk_a",
      aws_route53_hosted_zone_dnssec.this["shop"].signing_status == "SIGNING",
      keys(aws_route53_hosted_zone_dnssec.this) == ["root", "shop"],
      output.governance.zones["shop"].dnssec == "signing",
      output.governance.zones["internal"].dnssec == "none",
    ])
    error_message = "KSKs take their status from active, and a zone with KSKs signs."
  }
}

run "turning_signing_off_withdraws_the_ds_record" {
  command = plan

  variables {
    zones = {
      root = {
        name             = "example.com"
        key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } }
      }
      shop = {
        name             = "shop.example.com"
        parent           = "root"
        dnssec_signing   = false
        key_signing_keys = { ksk_a = { kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666" } }
      }
    }
    records             = {}
    acknowledged_checks = ["public_zones_are_dnssec_signed"]
  }

  assert {
    condition = alltrue([
      aws_route53_hosted_zone_dnssec.this["shop"].signing_status == "NOT_SIGNING",
      length(aws_route53_record.ds) == 0,
      keys(aws_route53_record.delegation) == ["shop"],
    ])
    error_message = "NOT_SIGNING removes the DS record from the parent and keeps the delegation."
  }
}

# Query logging, contracts, alarms

run "query_logs_go_to_us_east_1_with_bounded_retention_and_a_scoped_policy" {
  command = plan

  assert {
    condition = alltrue([
      keys(aws_cloudwatch_log_group.query) == ["root", "shop"],
      aws_cloudwatch_log_group.query["shop"].region == "us-east-1",
      aws_cloudwatch_log_group.query["shop"].name == "/aws/route53/shop.example.com",
      aws_cloudwatch_log_group.query["shop"].retention_in_days == 30,
      aws_cloudwatch_log_group.query["shop"].kms_key_id == "arn:aws:kms:us-east-1:111122223333:key/44444444-5555-6666-7777-888888888888",
      keys(aws_route53_query_log.this) == ["root", "shop"],
      aws_cloudwatch_log_resource_policy.query[0].region == "us-east-1",
      aws_cloudwatch_log_resource_policy.query[0].policy_name == "shop-route53-query-logging",
    ])
    error_message = "public zones log to their own group in us-east-1, kept 30 days under the key; the private zone does not."
  }

  assert {
    condition = jsondecode(aws_cloudwatch_log_resource_policy.query[0].policy_document).Statement == [{
      Sid       = "Route53QueryLogging"
      Effect    = "Allow"
      Principal = { Service = "route53.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = [
        "arn:aws:logs:us-east-1:111122223333:log-group:/aws/route53/example.com:*",
        "arn:aws:logs:us-east-1:111122223333:log-group:/aws/route53/shop.example.com:*",
      ]
      Condition = {
        StringEquals = { "aws:SourceAccount" = "111122223333" }
        ArnLike      = { "aws:SourceArn" = ["arn:aws:route53:::hostedzone/Z0MOCKZONE000000000001", "arn:aws:route53:::hostedzone/Z0MOCKZONE000000000001"] }
      }
    }]
    error_message = "Route 53 may write only to these log groups, for this account's zones."
  }
}

run "an_account_policy_owned_elsewhere_is_not_written_but_still_emitted" {
  command = plan

  variables {
    query_logging = {
      kms_key_arn     = "arn:aws:kms:us-east-1:111122223333:key/44444444-5555-6666-7777-888888888888"
      resource_policy = false
    }
  }

  assert {
    condition = alltrue([
      length(aws_cloudwatch_log_resource_policy.query) == 0,
      !output.query_logging_resource_policy.managed_here,
      output.query_logging_resource_policy.region == "us-east-1",
      length(aws_route53_query_log.this) == 2,
    ])
    error_message = "resource_policy = false writes no policy and hands over what the existing one must allow."
  }
}

run "the_kms_contract_is_v2_with_no_via_service_on_service_principals" {
  command = plan

  assert {
    condition = alltrue([for e in output.kms_key_policy_requirements : alltrue([
      length(e.principals.services) == 1,
      length(e.principals.arns) == 0,
      !contains([for c in e.conditions : c.variable], "kms:ViaService"),
      e.purpose != "",
    ])])
    error_message = "every entry is a service-principal entry in contract v2, none conditioned on kms:ViaService."
  }

  assert {
    condition = alltrue([
      length(output.kms_key_policy_requirements) == 5,
      length(distinct([for e in output.kms_key_policy_requirements : e.sid])) == 5,
      [for e in output.kms_key_policy_requirements : e.actions if e.key == "arn:aws:kms:us-east-1:111122223333:key/22222222-3333-4444-5555-666666666666"] == [["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"], ["kms:CreateGrant"]],
      contains(flatten([for e in output.kms_key_policy_requirements : e.conditions]), { test = "ArnLike", variable = "aws:SourceArn", values = ["arn:aws:route53:::hostedzone/*"] }),
      contains(flatten([for e in output.kms_key_policy_requirements : e.conditions]), { test = "Bool", variable = "kms:GrantIsForAWSResource", values = ["true"] }),
      [for e in output.kms_key_policy_requirements : e.principals.services[0] if e.sid == "Route53QueryLogGroups"] == ["logs.us-east-1.amazonaws.com"],
    ])
    error_message = "two entries per DNSSEC key (sign, and grant for an AWS resource) and one for the log key, unique sids."
  }
}

run "alarms_watch_every_health_check_and_dnssec_failure_in_us_east_1" {
  command = plan

  assert {
    condition = alltrue([
      jsonencode(keys(aws_cloudwatch_metric_alarm.health_check)) == jsonencode(["all", "web"]),
      aws_cloudwatch_metric_alarm.health_check["web"].region == "us-east-1",
      aws_cloudwatch_metric_alarm.health_check["web"].alarm_name == "shop-route53-health-web",
      jsonencode(aws_cloudwatch_metric_alarm.health_check["web"].dimensions) == jsonencode({ HealthCheckId = "11111111-2222-3333-4444-555555555555" }),
      length(aws_cloudwatch_metric_alarm.dnssec) == 4,
      aws_cloudwatch_metric_alarm.dnssec["shop/DNSSECKeySigningKeysNeedingAction"].metric_name == "DNSSECKeySigningKeysNeedingAction",
      aws_cloudwatch_metric_alarm.dnssec["shop/DNSSECInternalFailure"].alarm_actions == toset(["arn:aws:sns:us-east-1:111122223333:dns-alarms", "arn:aws:sns:us-east-1:111122223333:dns-pager"]),
      aws_cloudwatch_metric_alarm.health_check["web"].ok_actions == toset(["arn:aws:sns:us-east-1:111122223333:dns-alarms", "arn:aws:sns:us-east-1:111122223333:dns-pager"]),
    ])
    error_message = "each health check and each signing zone's two DNSSEC metrics alarm in us-east-1, where Route 53 publishes them."
  }
}

run "a_calculated_check_names_its_children_by_key" {
  command = plan

  assert {
    condition = alltrue([
      aws_route53_health_check.calculated["all"].type == "CALCULATED",
      aws_route53_health_check.calculated["all"].child_healthchecks == toset(["11111111-2222-3333-4444-555555555555"]),
      aws_route53_health_check.this["web"].request_interval == 30,
      aws_route53_health_check.this["web"].failure_threshold == 3,
    ])
    error_message = "children given by key resolve to the endpoint checks' IDs."
  }
}

run "the_deployer_policy_covers_what_is_configured" {
  command = plan

  assert {
    condition = alltrue([
      contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "PrivateZoneVpcs"),
      contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "QueryLogGroups"),
      contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "Alarms"),
      [for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Resource if s.Sid == "QueryLogGroups"][0] == [
        "arn:aws:logs:us-east-1:111122223333:log-group:/aws/route53/example.com",
        "arn:aws:logs:us-east-1:111122223333:log-group:/aws/route53/shop.example.com",
      ],
    ])
    error_message = "the apply role gets the statements for private zones, query logging and alarms, the log groups by ARN."
  }
}

run "without_logging_dnssec_private_zones_or_alarms_the_deployer_policy_is_route53_only" {
  command = plan

  variables {
    zones = {
      shop = { name = "shop.example.com", query_logging = false }
    }
    records             = {}
    health_checks       = {}
    alarm_actions       = []
    acknowledged_checks = ["public_zones_log_queries", "public_zones_are_dnssec_signed"]
  }

  assert {
    condition = alltrue([
      [for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid] == ["Route53Read", "CreateZonesAndHealthChecks", "ManageZones", "ManageHealthChecks", "DeleteQueryLogging"],
      output.deployer_requirements.dnssec_keys == null,
      length(aws_cloudwatch_log_group.query) == 0,
      output.query_logging_resource_policy == null,
      length(output.kms_key_policy_requirements) == 0,
    ])
    error_message = "nothing in logs, ec2, cloudwatch or KMS when nothing needs it."
  }
}

run "create_false_plans_nothing_and_outputs_null" {
  command = plan

  variables {
    create = false
  }

  assert {
    condition = alltrue([
      length(aws_route53_zone.public) == 0, length(aws_route53_zone.private) == 0,
      length(aws_route53_zone_association.this) == 0, length(aws_route53_vpc_association_authorization.this) == 0,
      length(aws_route53_record.this) == 0, length(aws_route53_record.acm_validation) == 0,
      length(aws_route53_record.delegation) == 0, length(aws_route53_record.ds) == 0,
      length(aws_route53_health_check.this) == 0, length(aws_route53_health_check.calculated) == 0,
      length(aws_cloudwatch_log_group.query) == 0, length(aws_cloudwatch_log_resource_policy.query) == 0,
      length(aws_route53_query_log.this) == 0, length(aws_route53_key_signing_key.this) == 0,
      length(aws_route53_hosted_zone_dnssec.this) == 0, length(aws_cloudwatch_metric_alarm.health_check) == 0,
      length(aws_cloudwatch_metric_alarm.dnssec) == 0,
      length(data.aws_partition.current) == 0, length(data.aws_caller_identity.current) == 0,
    ])
    error_message = "create = false plans no resource and reads nothing."
  }

  assert {
    condition = alltrue([
      output.zones == null, output.records == null, output.acm_validation == null, output.health_checks == null,
      output.query_log_groups == null, output.dnssec == null, output.parent_zone_requirements == null,
      output.vpc_association_requirements == null, output.query_logging_resource_policy == null,
      output.kms_key_policy_requirements == null, output.deployer_requirements == null,
      output.governance == null, output.verify_commands == null,
    ])
    error_message = "create = false leaves every output null."
  }
}
