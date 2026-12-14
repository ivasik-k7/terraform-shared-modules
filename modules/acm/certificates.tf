# ACM fixes Export at creation; the provider would update it in place, so this replaces.
# https://docs.aws.amazon.com/acm/latest/APIReference/API_CertificateOptions.html
resource "terraform_data" "export_choice" {
  for_each = local.certificates

  input = each.value.exportable
}

resource "aws_acm_certificate" "this" {
  for_each = local.certificates

  region                    = local.certificate_regions[each.key]
  domain_name               = each.value.domain_name
  subject_alternative_names = local.certificate_names[each.key]
  key_algorithm             = each.value.key_algorithm
  validation_method         = each.value.certificate_authority_arn == "" ? "DNS" : null
  certificate_authority_arn = each.value.certificate_authority_arn != "" ? each.value.certificate_authority_arn : null

  dynamic "options" {
    for_each = each.value.exportable ? [true] : []
    content {
      export = "ENABLED"
    }
  }

  tags = merge(var.tags, { Name = each.value.domain_name }, each.value.tags, local.module_tags)

  lifecycle {
    # Names, key algorithm and CA force replacement, and ACM refuses to delete
    # a certificate in use, so the new one has to exist first.
    create_before_destroy = true
    replace_triggered_by  = [terraform_data.export_choice[each.key]]

    precondition {
      condition     = length(lookup(local.uncovered_domains, each.key, [])) == 0
      error_message = "certificates.${each.key}: ${join(", ", lookup(local.uncovered_domains, each.key, []))} has no zone in existing_zones. With existing_zones set, the module waits for every public certificate to be ISSUED, and a name nobody validates would hold the apply for 75 minutes and then fail. Add its zone, or request this certificate from a module call without existing_zones and hand its validation_records to the DNS owner."
    }
  }
}
