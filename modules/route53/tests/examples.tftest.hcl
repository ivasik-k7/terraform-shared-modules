# Every example plans without an unacknowledged warning. Mocked provider: every
# zone gets one ID, and no replacement is ever reported.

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

run "basic_plans" {
  command = plan

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = length(module.dns.parent_zone_requirements["shop"].ns.records) == 4
    error_message = "the basic zone hands its four name servers to the parent."
  }
}

run "complete_plans_with_every_contract" {
  command = plan

  module {
    source = "./examples/complete"
  }

  assert {
    condition = alltrue([
      length(module.dns.kms_key_policy_requirements) == 5,
      keys(module.dns.vpc_association_requirements) == ["internal/payments"],
      keys(module.dns.parent_zone_requirements) == ["root"],
      module.dns.governance.zones["shop"].dnssec == "signing",
      module.dns.governance.records["fallback"] == "id:Z0987654321ABCDEFGHIJ",
      module.dns.governance.acm_validation == { "api.example.net" = "existing:example.net", "shop.example.com" = "zone:shop" },
    ])
    error_message = "the complete example exercises DNSSEC on two keys, the log key, a cross-account VPC, delegation, the zone_id fallback and ACM validation."
  }
}
