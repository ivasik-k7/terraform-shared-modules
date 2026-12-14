# Properties of the module, one run each. Mocked provider: it reports no
# replacements, so what forces one is documented in the README, not tested.

# Computed attributes stay unknown at plan, as for a certificate not yet requested.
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

# The certificate as ACM describes it once requested; every certificate gets
# the whole set, and the module picks the entries for its own names.
mock_provider "aws" {
  alias = "requested"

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
  mock_resource "aws_acm_certificate" {
    override_during = plan
    defaults = {
      arn    = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
      status = "PENDING_VALIDATION"
      domain_validation_options = [
        { domain_name = "example.com", resource_record_name = "_a1.example.com.", resource_record_type = "CNAME", resource_record_value = "_a2.acm-validations.aws." },
        { domain_name = "*.example.com", resource_record_name = "_a1.example.com.", resource_record_type = "CNAME", resource_record_value = "_a2.acm-validations.aws." },
        { domain_name = "www.example.com", resource_record_name = "_b1.www.example.com.", resource_record_type = "CNAME", resource_record_value = "_b2.acm-validations.aws." },
        { domain_name = "api.example.com", resource_record_name = "_c1.api.example.com.", resource_record_type = "CNAME", resource_record_value = "_c2.acm-validations.aws." },
      ]
    }
  }
}

# The baseline is fully configured, so no advisory check fires: terraform test
# fails a run on any check it does not expect.
variables {
  certificates = {
    site = {
      domain_name               = "example.com"
      subject_alternative_names = ["*.example.com", "www.example.com"]
      for_cloudfront            = true
    }
    api = {
      domain_name = "api.example.com"
    }
  }
  existing_zones = { "example.com" = "Z0123456789ABCDEFGHIJ" }
  tags           = { CostCentre = "cc-1234" }
}

run "a_cloudfront_certificate_is_requested_in_us_east_1_and_others_in_the_providers_region" {
  command = plan

  assert {
    condition = alltrue([
      aws_acm_certificate.this["site"].region == "us-east-1",
      aws_acm_certificate.this["api"].region == "eu-west-2",
      aws_acm_certificate_validation.this["site"].region == "us-east-1",
      output.certificates["site"].region == "us-east-1",
    ])
    error_message = "for_cloudfront puts the certificate, and the wait for it, in us-east-1; the rest stay in the provider's Region."
  }
}

run "certificates_are_dns_validated_rsa_2048_and_carry_every_name" {
  command = plan

  assert {
    condition = alltrue([
      aws_acm_certificate.this["site"].validation_method == "DNS",
      aws_acm_certificate.this["site"].key_algorithm == "RSA_2048",
      aws_acm_certificate.this["site"].certificate_authority_arn == null,
      toset(aws_acm_certificate.this["site"].subject_alternative_names) == toset(["example.com", "*.example.com", "www.example.com"]),
      jsonencode(output.certificates["site"].subject_alternative_names) == jsonencode(["example.com", "*.example.com", "www.example.com"]),
    ])
    error_message = "DNS validation, RSA 2048, and every name requested and output with the subject first."
  }
}

# Record keys come from the caller's names, not from the unknown
# domain_validation_options, so a certificate not yet requested still plans.
run "records_are_keyed_on_the_callers_names_and_a_wildcard_shares_its_apex" {
  command = plan

  assert {
    condition     = keys(aws_route53_record.validation) == ["api.example.com", "example.com", "www.example.com"]
    error_message = "one record per domain: *.example.com reuses example.com's."
  }

  assert {
    condition = alltrue([
      length(output.validation_records) == 3,
      output.validation_records[1].certificate == "site",
      output.validation_records[1].type == "CNAME",
    ])
    error_message = "the number of records is known at plan, each tagged with the first certificate needing it."
  }
}

run "record_contents_come_from_acm_and_each_pair_appears_once" {
  command = plan

  providers = {
    aws = aws.requested
  }

  assert {
    condition = alltrue([
      aws_route53_record.validation["example.com"].name == "_a1.example.com.",
      aws_route53_record.validation["example.com"].records == toset(["_a2.acm-validations.aws."]),
      aws_route53_record.validation["example.com"].type == "CNAME",
      aws_route53_record.validation["example.com"].zone_id == "Z0123456789ABCDEFGHIJ",
      aws_route53_record.validation["example.com"].allow_overwrite == true,
      aws_route53_record.validation["example.com"].ttl == 300,
    ])
    error_message = "the apex's CNAME, from ACM, written in the zone, overwriting a copy another certificate wrote."
  }

  assert {
    condition = jsonencode(output.validation_records) == jsonencode([
      { domain = "api.example.com", certificate = "api", name = "_c1.api.example.com.", type = "CNAME", value = "_c2.acm-validations.aws." },
      { domain = "example.com", certificate = "site", name = "_a1.example.com.", type = "CNAME", value = "_a2.acm-validations.aws." },
      { domain = "www.example.com", certificate = "site", name = "_b1.www.example.com.", type = "CNAME", value = "_b2.acm-validations.aws." },
    ])
    error_message = "every name/value pair once, in domain order."
  }
}

run "a_name_in_two_certificates_is_written_once" {
  command = plan

  variables {
    certificates = {
      cdn = { domain_name = "example.com", subject_alternative_names = ["*.example.com"], for_cloudfront = true }
      alb = { domain_name = "example.com", subject_alternative_names = ["www.example.com"] }
    }
  }

  assert {
    condition     = keys(aws_route53_record.validation) == ["example.com", "www.example.com"]
    error_message = "ACM's record is per domain and account, so the second certificate reuses the first's."
  }

  assert {
    condition     = keys(aws_acm_certificate_validation.this) == ["alb", "cdn"]
    error_message = "each certificate still waits for its own issuance."
  }
}

run "with_existing_zones_dependants_get_the_arn_after_issuance" {
  command = plan

  assert {
    condition     = keys(aws_acm_certificate_validation.this) == ["api", "site"]
    error_message = "every public certificate has a validation to wait on."
  }

  assert {
    condition     = output.governance.validation == "dns_in_module"
    error_message = "governance records that the module validates."
  }
}

run "without_existing_zones_nothing_is_written_and_nothing_waits" {
  command = plan

  variables {
    existing_zones = {}
  }

  assert {
    condition = alltrue([
      length(aws_route53_record.validation) == 0,
      length(aws_acm_certificate_validation.this) == 0,
      length(output.validation_records) == 3,
      output.governance.validation == "dns_by_the_zone_owner",
      length(jsondecode(output.deployer_requirements.iam_policy).Statement) == 2,
    ])
    error_message = "the records are handed out, not written; the deployer needs no Route 53 access."
  }
}

run "the_zone_with_the_longest_matching_domain_is_used" {
  command = plan

  variables {
    certificates = {
      app = { domain_name = "app.example.com", subject_alternative_names = ["*.app.example.com", "example.com"] }
    }
    existing_zones = {
      "example.com"     = "Z0123456789ABCDEFGHIJ"
      "app.example.com" = "Z9999999999ABCDEFGHIJ"
    }
  }

  assert {
    condition = alltrue([
      aws_route53_record.validation["app.example.com"].zone_id == "Z9999999999ABCDEFGHIJ",
      aws_route53_record.validation["example.com"].zone_id == "Z0123456789ABCDEFGHIJ",
    ])
    error_message = "app.example.com's names go to the delegated zone, the apex to the parent."
  }
}

run "existing_zones_match_without_case_or_a_trailing_dot" {
  command = plan

  variables {
    existing_zones = { "Example.COM." = "Z0123456789ABCDEFGHIJ" }
  }

  assert {
    condition     = aws_route53_record.validation["example.com"].zone_id == "Z0123456789ABCDEFGHIJ"
    error_message = "a zone name is normalised as modules/route53 normalises it, so one map serves both."
  }
}

run "a_private_certificate_is_issued_by_the_ca_without_validation" {
  command = plan

  variables {
    certificates = {
      internal = {
        domain_name               = "orders.internal.example"
        certificate_authority_arn = "arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555"
      }
    }
    existing_zones = {}
  }

  assert {
    condition = alltrue([
      aws_acm_certificate.this["internal"].certificate_authority_arn == "arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555",
      length(output.validation_records) == 0,
      output.governance.certificates["internal"].issuer == "private_ca",
      output.governance.certificates["internal"].private_key_exportable == true,
      jsonencode(output.deployer_requirements.private_ca.certificate_authorities) == jsonencode(["arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555"]),
    ])
    error_message = "a private certificate has no validation records, and the CA owner's grant is in deployer_requirements."
  }
}

run "a_private_certificate_needs_no_zone_beside_validated_ones" {
  command = plan

  variables {
    certificates = {
      site     = { domain_name = "example.com" }
      internal = { domain_name = "orders.internal.example", certificate_authority_arn = "arn:aws:acm-pca:eu-west-2:111122223333:certificate-authority/11111111-2222-3333-4444-555555555555" }
    }
  }

  assert {
    condition     = keys(aws_acm_certificate_validation.this) == ["site"]
    error_message = "only public certificates wait, and only they need a zone."
  }
}

run "exportable_requests_the_export_option" {
  command = plan

  variables {
    certificates = {
      partner = { domain_name = "partner.example.com", exportable = true }
      site    = { domain_name = "example.com" }
    }
    acknowledged_checks = ["private_keys_stay_in_aws"]
  }

  assert {
    condition = alltrue([
      aws_acm_certificate.this["partner"].options[0].export == "ENABLED",
      terraform_data.export_choice["partner"].input == true,
      terraform_data.export_choice["site"].input == false,
      output.governance.certificates["partner"].private_key_exportable == true,
      output.governance.certificates["site"].private_key_exportable == false,
      jsonencode(output.governance.acknowledged_checks) == jsonencode(["private_keys_stay_in_aws"]),
    ])
    error_message = "export is requested at creation and tracked, so changing it replaces the certificate."
  }
}

run "module_tags_are_added_last" {
  command = plan

  variables {
    tags = { CostCentre = "cc-1234", Module = "something-else" }
    certificates = {
      site = { domain_name = "example.com", tags = { Name = "shell", ManagedBy = "someone" } }
    }
  }

  assert {
    condition     = jsonencode(aws_acm_certificate.this["site"].tags) == jsonencode({ CostCentre = "cc-1234", ManagedBy = "Terraform", Module = "acm", Name = "shell" })
    error_message = "caller and per-certificate tags are kept, and the module's own keys cannot be overridden."
  }
}

run "the_deployer_writes_only_cnames_in_the_given_zones" {
  command = plan

  assert {
    condition = alltrue([
      [for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Resource if s.Sid == "ManageCertificates"][0] == ["arn:aws:acm:eu-west-2:111122223333:certificate/*", "arn:aws:acm:us-east-1:111122223333:certificate/*"],
      [for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Resource if s.Sid == "WriteValidationRecords"][0] == ["arn:aws:route53:::hostedzone/Z0123456789ABCDEFGHIJ"],
      [for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Condition if s.Sid == "WriteValidationRecords"][0]["ForAllValues:StringEquals"]["route53:ChangeResourceRecordSetsRecordTypes"] == ["CNAME"],
      output.deployer_requirements.private_ca == null,
    ])
    error_message = "certificates in the two Regions used, CNAME changes in the given zone only."
  }
}

run "create_false_plans_nothing_and_outputs_null" {
  command = plan

  variables {
    create = false
  }

  assert {
    condition = alltrue([
      length(aws_acm_certificate.this) == 0,
      length(aws_route53_record.validation) == 0,
      length(aws_acm_certificate_validation.this) == 0,
      length(terraform_data.export_choice) == 0,
      length(data.aws_route53_zone.validation) == 0,
    ])
    error_message = "create = false plans no resource and reads nothing."
  }

  assert {
    condition = alltrue([
      output.certificates == null, output.validation_records == null, output.governance == null,
      output.verify_commands == null, output.deployer_requirements == null,
    ])
    error_message = "create = false leaves every output null."
  }
}
