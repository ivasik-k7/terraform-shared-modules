# Every example plans without an unacknowledged warning. Mocked provider: no
# replacements are reported, and computed attributes are unknown at plan.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_route53_zone" {
    override_during = plan
    defaults        = { private_zone = false }
  }
}

run "basic_plans" {
  command = plan

  module {
    source = "./examples/basic"
  }

  variables {
    zone_id = "Z0123456789ABCDEFGHIJ"
  }
}

run "complete_plans_with_one_record_per_domain" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    zone_id        = "Z0123456789ABCDEFGHIJ"
    app_zone_id    = "Z9999999999ABCDEFGHIJ"
    private_ca_arn = "arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555"
  }

  assert {
    condition = alltrue([
      length(output.governance.certificates) == 5,
      output.governance.certificates["cdn"].region == "us-east-1",
      output.governance.certificates["app"].region == "eu-west-1",
      output.governance.certificates["internal"].validated == "not_needed",
    ])
    error_message = "five certificates, in the Regions their use needs; the private one needs no validation."
  }
}

run "cross_account_plans_and_hands_out_the_records" {
  command = plan

  module {
    source = "./examples/cross-account"
  }

  assert {
    condition     = length(output.validation_records) == 2
    error_message = "shop.example.com (shared by its wildcard) and api.shop.example.com: two records for the DNS account."
  }
}
