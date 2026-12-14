# Resources: what callers wire to their other resources.

output "certificates" {
  description = "Per key of var.certificates: arn, region, domain_name, subject_alternative_names (every name of the certificate, domain_name first: what modules/cloudfront takes as certificate_domains) and status. With existing_zones set, arn comes from the validation, so anything that reads it waits until the certificate is ISSUED, and status is ISSUED (unknown at plan). Without existing_zones, arn is known as soon as ACM accepts the request and the certificate stays PENDING_VALIDATION until the DNS owner writes validation_records: CloudFront and load balancers refuse it until then. Give a CloudFront distribution the arn of a for_cloudfront certificate (us-east-1)."
  value = !local.create ? null : { for k, c in local.certificates : k => {
    arn                       = contains(local.waits, k) ? aws_acm_certificate_validation.this[k].certificate_arn : aws_acm_certificate.this[k].arn
    region                    = local.certificate_regions[k]
    domain_name               = c.domain_name
    subject_alternative_names = local.certificate_names[k]
    # Reading the validation's id keeps status unknown at plan rather than PENDING_VALIDATION.
    status = contains(local.waits, k) ? (aws_acm_certificate_validation.this[k].id == "" ? aws_acm_certificate.this[k].status : "ISSUED") : aws_acm_certificate.this[k].status
  } }
}

# Contracts: facts another team acts on, as data rather than prose.

output "validation_records" {
  description = "The DNS validation CNAMEs, for whoever owns the zones: list of { domain, certificate, name, type, value }, one entry per record; domain (the validated name, wildcard prefix stripped) is known at plan, so a consumer can key on it. A wildcard and its apex share one record, as does a name in two certificates or Regions of this account, so each appears once; certificate is the first key (in order) that needs it. Names and values end in a dot. They must stay in public DNS for as long as the certificates live: ACM re-checks them at every renewal. Pass the list unchanged to modules/route53's acm_validation_records in the account that owns the zone. Written by this module already when existing_zones is set. Contents are known after the apply; the number of entries at plan."
  value       = !local.create ? null : [for d in local.validation_domains : local.validation_records[d]]
}

output "governance" {
  description = "The posture as data: assert on it in tests, diff it in a change review."
  value = !local.create ? null : {
    validation = local.validate_in_module ? "dns_in_module" : "dns_by_the_zone_owner"
    certificates = { for k, c in local.certificates : k => {
      region                          = local.certificate_regions[k]
      for_cloudfront                  = c.for_cloudfront
      key_algorithm                   = c.key_algorithm
      issuer                          = c.certificate_authority_arn == "" ? "amazon_public" : "private_ca"
      validated                       = c.certificate_authority_arn == "" ? (local.validate_in_module ? "dns_in_module" : "dns_by_the_zone_owner") : "not_needed"
      private_key_exportable          = c.exportable || c.certificate_authority_arn != ""
      certificate_transparency_logged = c.certificate_authority_arn == ""
      wildcard_names                  = local.wildcard_names[k]
      name_count                      = length(local.certificate_names[k])
    } }
    renewal             = "ACM renews a public certificate 45 days before expiry if it is in use by an AWS service and every validation CNAME is still in public DNS; it renews a private certificate if it is in use or exported. Deleting a validation record stops renewal."
    acknowledged_checks = sort(var.acknowledged_checks)
  }
}

output "verify_commands" {
  description = "AWS CLI commands to run from CloudShell after an apply, per certificate: status, where it is used, renewal eligibility, expiry and per-name validation status."
  value = !local.create ? null : { for k, c in local.certificates : k => join(" ", [
    "aws acm describe-certificate --region ${local.certificate_regions[k]}",
    "--certificate-arn ${aws_acm_certificate.this[k].arn}",
    "--query 'Certificate.{Status:Status,InUseBy:InUseBy,RenewalEligibility:RenewalEligibility,NotAfter:NotAfter,Renewal:RenewalSummary.RenewalStatus,Names:DomainValidationOptions[].[DomainName,ValidationStatus]}'",
  ]) }
}

output "deployer_requirements" {
  description = "IAM the principal running Terraform needs for this module, as an identity policy: request (acm:RequestCertificate takes no resource), read, tag and delete certificates in the Regions used, and with existing_zones, read the zones and write CNAMEs in them only. Attach iam_policy to the HCP Terraform apply role. private_ca says what a Private CA's owner must grant; null without private certificates."
  value = !local.create ? null : {
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [
          {
            Sid      = "RequestCertificates"
            Effect   = "Allow"
            Action   = ["acm:RequestCertificate"]
            Resource = "*"
          },
          {
            Sid    = "ManageCertificates"
            Effect = "Allow"
            Action = [
              "acm:AddTagsToCertificate", "acm:DeleteCertificate", "acm:DescribeCertificate",
              "acm:ListTagsForCertificate", "acm:RemoveTagsFromCertificate", "acm:UpdateCertificateOptions",
            ]
            Resource = [for r in sort(distinct(values(local.certificate_regions))) : "arn:${local.partition}:acm:${r}:${local.account_id}:certificate/*"]
          },
        ],
        [for s in [
          {
            Sid       = "WriteValidationRecords"
            Effect    = "Allow"
            Action    = ["route53:ChangeResourceRecordSets"]
            Resource  = [for z in sort(distinct(values(local.existing_zones))) : "arn:${local.partition}:route53:::hostedzone/${z}"]
            Condition = { "ForAllValues:StringEquals" = { "route53:ChangeResourceRecordSetsRecordTypes" = ["CNAME"] } }
          },
          {
            Sid      = "ReadValidationZones"
            Effect   = "Allow"
            Action   = ["route53:GetHostedZone", "route53:ListResourceRecordSets", "route53:ListTagsForResource"]
            Resource = [for z in sort(distinct(values(local.existing_zones))) : "arn:${local.partition}:route53:::hostedzone/${z}"]
          },
          {
            Sid      = "ReadRecordChanges"
            Effect   = "Allow"
            Action   = ["route53:GetChange"]
            Resource = "arn:${local.partition}:route53:::change/*"
          },
        ] : s if local.validate_in_module],
      )
    })
    private_ca = length(local.private_keys) == 0 ? null : {
      certificate_authorities = sort(distinct([for k in local.private_keys : local.certificates[k].certificate_authority_arn]))
      requirement             = "In the CA's account, ACM needs permission to issue and renew from it (CreatePermission for acm.amazonaws.com); from another account, the CA needs a resource policy (PutPolicy) naming this account. https://docs.aws.amazon.com/acm/latest/userguide/ca-access.html"
    }
  }
}
