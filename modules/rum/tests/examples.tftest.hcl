# Every example plans without a warning it does not acknowledge: examples are
# what readers copy, so a broken one is a broken build.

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
}

run "basic_plans_with_the_default_alarms" {
  command = plan

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = jsonencode(output.csp_sources.connect_src) == jsonencode(["https://dataplane.rum.eu-west-2.amazonaws.com", "https://cognito-identity.eu-west-2.amazonaws.com"])
    error_message = "The basic call needs the London data plane and Cognito Identity in connect-src."
  }
}

run "complete_plans_with_every_alarm_and_the_snippet_hash" {
  command = plan

  module {
    source = "./examples/complete"
  }

  assert {
    condition = alltrue([
      length(output.governance.alarms) == 6,
      output.governance.extended_metrics == 6,
      output.governance.web_client_delivery == "cdn",
      length(output.csp_sources.script_src) == 2,
      jsonencode(output.governance.acknowledged_checks) == jsonencode(["cookies_need_consent"]),
    ])
    error_message = "Six alarms, six extended metric definitions, the CDN loader with its hash."
  }
}

run "mfe_observability_puts_the_rum_origins_in_the_distributions_csp" {
  command = plan

  module {
    source = "./examples/mfe-observability"
  }

  assert {
    condition     = strcontains(output.content_security_policy, "connect-src 'self' https://dataplane.rum.eu-west-2.amazonaws.com https://cognito-identity.eu-west-2.amazonaws.com")
    error_message = "The distribution's CSP admits the RUM data plane and Cognito Identity."
  }
}
