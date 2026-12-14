variable "create" {
  description = "Create the resources. false plans nothing and leaves every output null."
  type        = bool
  default     = true
  nullable    = false
}

variable "certificates" {
  description = <<-EOT
    ACM certificates to request, keyed by a name of your choosing (static: it is the resource address). Public certificates are free; they are validated by DNS only.
    - domain_name: the subject (CN), lowercase, at most 64 characters. A wildcard (*.example.com) covers one level and not the apex.
    - subject_alternative_names: further names. With domain_name, at most 100 names; ACM's default quota is 10 per certificate.
    - key_algorithm: RSA_2048 (default), EC_prime256v1 or EC_secp384r1, the three ACM issues. CloudFront accepts all three; not every client accepts ECDSA.
    - region: Region to request the certificate in. Empty: the provider's Region, or us-east-1 when for_cloudfront is true.
    - for_cloudfront: the certificate is a CloudFront viewer certificate, so it must be in us-east-1. Any other region is refused.
    - exportable: allow exporting the certificate and its private key (ExportCertificate). No charge for the certificate; export-certificate API calls beyond 10,000 a month cost $0.50 per 10,000. Fixed at creation: changing it replaces the certificate. Public certificates only.
    - certificate_authority_arn: issue a private certificate from this AWS Private CA instead. Free while used with services integrated with ACM; the CA ($400 a month, general-purpose mode) and exports are billed to the CA's owner and exporter.
    - tags: tags for this certificate only, merged over var.tags.
    Changing domain_name, subject_alternative_names, key_algorithm, certificate_authority_arn or exportable replaces the certificate (a new one is created and validated before the old one is deleted).
  EOT
  type = map(object({
    domain_name               = string
    subject_alternative_names = optional(list(string), [])
    key_algorithm             = optional(string, "RSA_2048")
    region                    = optional(string, "")
    for_cloudfront            = optional(bool, false)
    exportable                = optional(bool, false)
    certificate_authority_arn = optional(string, "")
    tags                      = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for k in keys(var.certificates) : can(regex("^[a-z0-9][a-z0-9_-]{0,62}$", k))])
    error_message = "certificates keys must be 1-63 of lowercase letters, digits, _ and -, starting with a letter or digit."
  }

  validation {
    # RequestCertificate's DomainName pattern: lowercase labels, an optional leading *.
    # https://docs.aws.amazon.com/acm/latest/APIReference/API_RequestCertificate.html
    condition = alltrue(flatten([for c in values(var.certificates) : [
      for n in concat([c.domain_name], c.subject_alternative_names) :
      length(n) <= 253 && can(regex("^(\\*\\.)?(([a-z0-9]|[a-z0-9][a-z0-9-]{0,61}[a-z0-9])\\.)+[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$", n))
    ]]))
    error_message = "Every domain_name and subject_alternative_names entry must be a lowercase fully qualified name of at most 253 characters, without a trailing dot, with * only as the whole leftmost label (*.example.com)."
  }

  validation {
    condition     = alltrue([for c in values(var.certificates) : length(c.domain_name) <= 64])
    error_message = "domain_name becomes the certificate's common name, which RFC 5280 limits to 64 characters. Put a longer name in subject_alternative_names and a shorter one in domain_name."
  }

  validation {
    condition     = alltrue([for c in values(var.certificates) : length(distinct(concat([c.domain_name], c.subject_alternative_names))) <= 100])
    error_message = "A certificate holds at most 100 names, domain_name included (ACM's hard limit; the default quota is 10)."
  }

  validation {
    # RSA_1024, RSA_3072, RSA_4096 and EC_secp521r1 are for imported certificates only.
    # https://docs.aws.amazon.com/acm/latest/userguide/acm-certificate-characteristics.html
    condition     = alltrue([for c in values(var.certificates) : contains(["RSA_2048", "EC_prime256v1", "EC_secp384r1"], c.key_algorithm)])
    error_message = "key_algorithm must be RSA_2048, EC_prime256v1 or EC_secp384r1: ACM requests no other algorithm (the others are for imported certificates, see modules/acm-import)."
  }

  validation {
    condition     = alltrue([for c in values(var.certificates) : c.region == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", c.region))])
    error_message = "region must be empty (the provider's Region) or a Region name such as eu-west-2."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html
    condition     = alltrue([for c in values(var.certificates) : c.for_cloudfront ? contains(["", "us-east-1"], c.region) : true])
    error_message = "A certificate with for_cloudfront = true must be in us-east-1: CloudFront uses viewer certificates from US East (N. Virginia) only. Leave region empty and the module puts it there."
  }

  validation {
    condition     = alltrue([for c in values(var.certificates) : c.certificate_authority_arn == "" ? true : can(regex("^arn:aws[a-z-]*:acm-pca:[a-z0-9-]+:[0-9]{12}:certificate-authority/[0-9a-f-]{36}$", c.certificate_authority_arn))])
    error_message = "certificate_authority_arn must be empty or an AWS Private CA ARN (arn:aws:acm-pca:<region>:<account>:certificate-authority/<id>)."
  }

  validation {
    condition     = alltrue([for c in values(var.certificates) : c.certificate_authority_arn == "" ? true : !c.exportable])
    error_message = "exportable applies to public certificates. A private certificate from AWS Private CA can be exported without it."
  }
}

variable "existing_zones" {
  description = "Route 53 public hosted zones in THIS account to validate in, as zone name => hosted zone ID ({ \"example.com\" = \"Z0123456789ABCDEFGHIJ\" }). Names are matched without case or a trailing dot, as modules/route53's existing_zones are, so one map serves both modules. Each certificate name is validated in the zone with the longest name that is its suffix. Set: the module writes the validation CNAMEs and waits until every public certificate is ISSUED, so outputs.certificates' ARNs are usable as soon as they are known; every name of every public certificate must then have a zone. Empty: nothing is written and nothing waits; hand output.validation_records to whoever owns the DNS (another account, another provider), and certificates stay PENDING_VALIDATION until those records exist (ACM gives up after 72 hours)."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for n, id in var.existing_zones : can(regex("^([A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?\\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.?$", n)) ? can(regex("^[A-Z0-9]{1,32}$", id)) : false])
    error_message = "existing_zones maps a domain name (no wildcard) to a hosted zone ID like Z0123456789ABCDEFGHIJ (no /hostedzone/ prefix)."
  }

  validation {
    condition     = length(distinct([for n in keys(var.existing_zones) : lower(trimsuffix(n, "."))])) == length(var.existing_zones)
    error_message = "existing_zones names the same zone twice, differing only in case or a trailing dot."
  }
}

variable "tags" {
  description = "Tags for every certificate. The module adds ManagedBy and Module last, so they cannot be overridden."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "acknowledged_checks" {
  description = "Names of advisory checks whose warning is intended here (README, \"Advisory checks\"). An acknowledged check stays silent and is listed in output.governance."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for c in var.acknowledged_checks : contains(["private_keys_stay_in_aws"], c)])
    error_message = "acknowledged_checks names a check that does not exist. README \"Advisory checks\" lists them."
  }
}
