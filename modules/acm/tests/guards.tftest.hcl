# Every validation, precondition and check, with the input that trips it.
# Mocked provider: data sources return what the mock says, not Route 53.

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


variables {
  certificates = {
    site = {
      domain_name               = "example.com"
      subject_alternative_names = ["*.example.com"]
      for_cloudfront            = true
    }
  }
  existing_zones = { "example.com" = "Z0123456789ABCDEFGHIJ" }
}

# Validations

run "a_certificate_key_that_is_not_a_static_identifier_is_rejected" {
  command = plan

  variables {
    certificates = { "Site One" = { domain_name = "example.com" } }
  }

  expect_failures = [var.certificates]
}

run "an_uppercase_name_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "Example.com" } }
  }

  expect_failures = [var.certificates]
}

run "a_trailing_dot_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", subject_alternative_names = ["www.example.com."] } }
  }

  expect_failures = [var.certificates]
}

run "a_wildcard_that_is_not_the_leftmost_label_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "www.*.example.com" } }
  }

  expect_failures = [var.certificates]
}

run "a_subject_longer_than_64_characters_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "a-very-long-label-for-a-common-name-that-goes-on.and-on.example.com" } }
  }

  expect_failures = [var.certificates]
}

run "more_than_100_names_are_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", subject_alternative_names = [for i in range(100) : "host${i}.example.com"] } }
  }

  expect_failures = [var.certificates]
}

run "a_key_algorithm_acm_does_not_issue_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", key_algorithm = "RSA_4096" } }
  }

  expect_failures = [var.certificates]
}

run "a_malformed_region_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", region = "London" } }
  }

  expect_failures = [var.certificates]
}

run "a_cloudfront_certificate_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", for_cloudfront = true, region = "eu-west-2" } }
  }

  expect_failures = [var.certificates]
}

run "a_malformed_private_ca_is_rejected" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", certificate_authority_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  expect_failures = [var.certificates]
}

run "exportable_on_a_private_certificate_is_rejected" {
  command = plan

  variables {
    certificates = {
      site = {
        domain_name               = "orders.internal.example"
        exportable                = true
        certificate_authority_arn = "arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555"
      }
    }
  }

  expect_failures = [var.certificates]
}

run "a_zone_keyed_by_a_wildcard_is_rejected" {
  command = plan

  variables {
    existing_zones = { "*.example.com" = "Z0123456789ABCDEFGHIJ" }
  }

  expect_failures = [var.existing_zones]
}

run "a_zone_id_with_its_path_prefix_is_rejected" {
  command = plan

  variables {
    existing_zones = { "example.com" = "/hostedzone/Z0123456789ABCDEFGHIJ" }
  }

  expect_failures = [var.existing_zones]
}

run "a_zone_named_twice_is_rejected" {
  command = plan

  variables {
    existing_zones = { "example.com" = "Z0123456789ABCDEFGHIJ", "Example.com." = "Z0123456789ABCDEFGHIJ" }
  }

  expect_failures = [var.existing_zones]
}

run "an_unknown_check_name_is_rejected" {
  command = plan

  variables {
    acknowledged_checks = ["no_such_check"]
  }

  expect_failures = [var.acknowledged_checks]
}

# Preconditions

# A name nobody validates holds the apply for 75 minutes, then fails.
run "a_name_without_a_zone_is_refused_when_the_module_validates" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", subject_alternative_names = ["example.org"] } }
  }

  expect_failures = [aws_acm_certificate.this]
}

# Not tested: the private-zone refusal. mock_provider leaves the data source's
# private_zone null at plan, even under override_data.

# Checks

run "an_exportable_certificate_warns" {
  command = plan

  variables {
    certificates = { site = { domain_name = "example.com", exportable = true } }
  }

  expect_failures = [check.private_keys_stay_in_aws]
}
