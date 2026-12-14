# Every example plans without a warning it does not acknowledge: examples are
# what readers copy, so a broken one is a broken build.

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
}

mock_provider "archive" {}

run "basic_plans_one_alarmed_heartbeat" {
  command = plan

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = alltrue([output.canaries["home"].kind == "heartbeat", output.canaries["home"].name == "shop-home"])
    error_message = "One heartbeat canary named shop-home."
  }
}

run "complete_plans_every_kind" {
  command = plan

  module {
    source = "./examples/complete"
  }

  assert {
    condition = alltrue([
      length(output.governance.canaries) == 6,
      output.governance.canaries["api"].region == "us-east-1",
      output.governance.canaries["internal"].in_vpc,
      output.governance.canaries["nightly"].code == "s3",
      length(output.kms_key_policy_requirements) == 3,
      keys(output.network_contract) == ["internal"],
    ])
    error_message = "Six canaries of every kind, one in us-east-1 and one in a VPC; the artifact key and two log keys."
  }
}

run "mfe_observability_plans_against_the_cloudfront_module" {
  command = plan

  module {
    source = "./examples/mfe-observability"
  }

  variables {
    site_origin = "https://shop.example.com"
  }

  assert {
    condition     = alltrue([output.site == "https://shop.example.com", output.canaries["shell"].kind == "mfe"])
    error_message = "The mfe canary watches the site's own origin."
  }
}
