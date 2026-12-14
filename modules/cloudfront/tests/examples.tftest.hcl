# Every example plans without an unacknowledged warning. examples/mfe composes acm, route53,
# wafv2 and s3, so planning it checks their contracts against each other.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2", endpoint = "ec2.eu-west-2.amazonaws.com" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  # examples/mfe wires these ARNs between modules; known at plan, they let the
  # cloudfront checks and validations decide.
  mock_resource "aws_wafv2_web_acl" {
    override_during = plan
    defaults        = { arn = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/shop-edge/11111111-2222-3333-4444-555555555555" }
  }
  mock_resource "aws_acm_certificate" {
    override_during = plan
    defaults = {
      arn = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
      domain_validation_options = [{
        domain_name           = "shop.example.com"
        resource_record_name  = "_a1.shop.example.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_a2.acm-validations.aws."
      }]
    }
  }
  mock_resource "aws_acm_certificate_validation" {
    override_during = plan
    defaults        = { certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    override_during = plan
    defaults        = { arn = "arn:aws:logs:us-east-1:111122223333:log-group:aws-waf-logs-shop-edge" }
  }
}

run "basic_plans" {
  command = plan

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = jsonencode(module.cdn.governance.acknowledged_checks) == jsonencode(["viewer_tls_floor_is_enforced", "web_acl_is_attached"])
    error_message = "the smallest call acknowledges exactly the two decisions it makes."
  }
}

run "complete_plans_with_every_contract" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    api_origin_secret = "test-only-value"
  }

  assert {
    condition = alltrue([
      length(module.cdn.governance.acknowledged_checks) == 0,
      jsonencode(module.cdn.governance.router_behaviors) == jsonencode(["catalog", "shell"]),
      module.cdn.governance.access_logging == "s3",
      length(module.cdn.governance.alarms) == 3,
    ])
    error_message = "the complete example acknowledges nothing, routes the shell and catalog, logs to S3 and has three alarms."
  }
}

run "mfe_composes_the_edge_modules" {
  command = plan

  module {
    source = "./examples/mfe"
  }
}
