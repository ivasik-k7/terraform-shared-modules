# terraform-aws-acm

Public and private TLS certificates from AWS Certificate Manager, requested
in whichever Region their user needs (us-east-1 for CloudFront, the load
balancer's Region otherwise) from one provider configuration, validated by
DNS. With your hosted zones in this account, the module writes the validation
records and hands out each ARN only once the certificate is ISSUED. Without
them, it emits the records as data for the account that owns the DNS.

To bring a certificate issued elsewhere into ACM, use
[`modules/acm-import`](../acm-import); this module only requests certificates.

```hcl
module "certificates" {
  source  = "app.terraform.io/<org>/acm/aws"
  version = "~> 0.1"

  certificates = {
    site = {
      domain_name               = "example.com"
      subject_alternative_names = ["www.example.com"]
      for_cloudfront            = true # requested in us-east-1, whatever the provider's Region
    }
  }

  existing_zones = { "example.com" = var.zone_id } # public zone in this account; omit to hand out validation_records
}
```

Give `certificates["site"].arn` to the distribution or listener, and
`certificates["site"].subject_alternative_names` to `modules/cloudfront`'s
`certificate_domains`. Without `existing_zones`, re-export `validation_records` for the DNS account's workspace
(`tfe_outputs`), where [`modules/route53`](../route53) takes it as
`acm_validation_records`.

## Requirements

| Component | Supported | What a workspace must do |
|---|---|---|
| Terraform | `>= 1.9.0` | Set the workspace's Terraform version to 1.9 or later |
| `hashicorp/aws` | `>= 6.57.1, < 7.0.0` | Commit the `.terraform.lock.hcl`, and run `terraform init -upgrade` if it pins anything older. The per-resource `region` argument is a 6.x feature; 6.57.1 is the floor of the repository's other 6.x modules |
| IAM | `output.deployer_requirements.iam_policy` | Attach it to the apply role: ACM in the Regions used, and with `existing_zones`, CNAME changes in those zones only |
| DNS | Public hosted zones in this account (`existing_zones`), or a DNS owner who writes `validation_records` | Records in a private zone never validate |
| Private CA | Only for `certificate_authority_arn`: ACM's permission on the CA | `output.deployer_requirements.private_ca` |

The certificate map's keys are resource addresses: they must be known at
plan. Everything else, including record contents ACM only reveals after the
request, may be unknown; the records are keyed by your domain names, never by
`domain_validation_options`.

## What the module refuses

These fail at plan, with a message naming the field.

| Refused | Because |
|---|---|
| EMAIL and HTTP validation (not offered) | Email validation needs a person to approve every renewal, every 198 days, and AWS deprecates it for new certificates and renewals through 2027 ([email validation](https://docs.aws.amazon.com/acm/latest/userguide/email-validation.html)). HTTP validation exists only through CloudFront distribution tenants |
| A key algorithm other than `RSA_2048`, `EC_prime256v1`, `EC_secp384r1` | ACM requests no other; the rest are for imported certificates ([key algorithms](https://docs.aws.amazon.com/acm/latest/userguide/acm-certificate-characteristics.html)) |
| A name that is not lowercase, ends in a dot, or has `*` anywhere but as the whole leftmost label; a `domain_name` over 64 characters; more than 100 names | `RequestCertificate` refuses them; 64 is the common name's limit, 100 ACM's hard limit per certificate ([RequestCertificate](https://docs.aws.amazon.com/acm/latest/APIReference/API_RequestCertificate.html)) |
| `for_cloudfront = true` with a `region` other than us-east-1 | CloudFront takes viewer certificates from us-east-1 only ([CloudFront requirements](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html)) |
| `exportable` on a private certificate | It applies to public certificates; a private one can be exported without it |
| With `existing_zones` set, a public certificate with a name no zone covers | The module waits for every public certificate; a name nobody validates holds the apply for 75 minutes and then fails |
| A zone in `existing_zones` that is private | ACM resolves the CNAME in public DNS; the record would never validate and the apply would wait it out |

### Advisory checks

One `check` warns without refusing. It is silenced by naming it in
`acknowledged_checks`, and the decision is then listed in `output.governance`.
It is silent when `create = false`.

| Check | Warns when |
|---|---|
| `private_keys_stay_in_aws` | a public certificate is `exportable`: any principal allowed `acm:ExportCertificate` on it can take its private key out of AWS, and every copy must be exported again after each renewal |

## Validation, and what keeps a certificate renewing

ACM proves control of a name with one CNAME per name **and account**. A
wildcard shares its apex's record (`*.example.com` and `example.com` get the
same name and value), and so does the same name in another certificate or
Region of the account
([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)).
The module writes or emits each record once.

| `existing_zones` | The module | `certificates[*].arn` |
|---|---|---|
| set | writes the CNAMEs (TTL 300 s; `allow_overwrite`, since another certificate or workspace may have written the same record) and waits, up to 75 minutes, for ISSUED | known once ISSUED: a distribution or listener in the same apply gets a usable certificate |
| empty | writes nothing, waits for nothing; `validation_records` lists the CNAMEs | known at once, but PENDING_VALIDATION until the DNS owner writes the records. CloudFront and load balancers refuse it until then; ACM gives up after 72 hours, and the next plan requests the certificate again |

Managed renewal starts 45 days before expiry and happens without anyone
acting only while both hold
([renewal](https://docs.aws.amazon.com/acm/latest/userguide/dns-renewal-validation.html),
[eligibility](https://docs.aws.amazon.com/acm/latest/userguide/managed-renewal.html)):

- **The certificate is in use** by an AWS service (or, for a private
  certificate, exported). A certificate nobody attached is not renewed.
- **Every validation CNAME is still in public DNS.** Deleting one stops
  renewal; ACM then sends Health and EventBridge events 30, 15, 7, 3 and 1
  days before expiry.

`output.governance.renewal` states the same, for a change review.

`existing_zones` is matched without case or a trailing dot, exactly as
[`modules/route53`](../route53)'s `existing_zones`, so one map can be passed
to both. `certificates[*].status` is unknown at plan while the module waits
for issuance, and `ISSUED` once the apply has waited.

## Replacement

`domain_name`, `subject_alternative_names`, `key_algorithm` and
`certificate_authority_arn` force a new certificate (provider 6.57.1:
`ForceNew`, and a `CustomizeDiff` forcing it on name changes). `exportable`
does too, through `replace_triggered_by`: AWS documents export as fixed at
creation, while the provider would try to change it in place. Every
replacement creates the new certificate first (`create_before_destroy`), since
ACM refuses to delete a certificate that is in use. When the user of the
certificate is in **another workspace**, that workspace still holds the old
ARN: the provider retries the delete for 20 minutes and the apply fails. Apply
the consumer with the new ARN (a run trigger), then re-run this workspace.

## Examples

| Example | Shows |
|---|---|
| [`basic`](examples/basic) | One CloudFront certificate for an apex and `www`, validated in this account's zone |
| [`complete`](examples/complete) | Every input: CloudFront ECDSA wildcard, a regional certificate sharing its record, a delegated zone, an exportable and a private certificate |
| [`cross-account`](examples/cross-account) | Certificates in the application account, records written by the DNS account's workspace through `modules/route53` |

## Most-used inputs

The registry's Inputs tab is the reference; descriptions in `variables.tf` are
written to be read there.

| Name | Default | Notes |
|---|---|---|
| `certificates` | `{}` | The certificates, keyed by a static name: `domain_name`, `subject_alternative_names`, `key_algorithm`, `region`, `for_cloudfront`, `exportable`, `certificate_authority_arn`, `tags` |
| `existing_zones` | `{}` | zone name => public hosted zone ID in this account, the same map `modules/route53` takes. Set: records written and issuance awaited. Empty: records handed out |
| `tags` | `{}` | On every certificate; `Name` defaults to the certificate's `domain_name` |
| `acknowledged_checks` | `[]` | Advisory checks you have decided to live with |
| `create` | `true` | `false` plans nothing and leaves every output null |

## Contract outputs

| Output | For |
|---|---|
| `certificates` | Per key: `arn`, `region`, `domain_name`, `subject_alternative_names` (every name, `domain_name` first), `status`. For a `for_cloudfront` certificate, `modules/cloudfront` takes `arn` as `certificate_arn` and `subject_alternative_names` as `certificate_domains` |
| `validation_records` | `[{ domain, certificate, name, type, value }]`, one per record, for the zone's owner: `modules/route53`'s `acm_validation_records` takes it unchanged. Also emitted when the module writes them |
| `governance` | The posture as data: how names are validated, per certificate its Region, issuer, key algorithm, wildcard names, whether its key can leave AWS; the renewal conditions; acknowledged checks |
| `deployer_requirements` | The apply role's IAM policy; what a Private CA's owner grants |
| `verify_commands` | CloudShell: `aws acm describe-certificate` per certificate, in its Region: status, where it is used, renewal eligibility and status, expiry, per-name validation |

## Limits

- **Never applied against real AWS in this repository.** `terraform validate`
  passes on the newest 6.x; the plan tests run against a mocked provider and
  the 6.57.1 floor is not a CI leg. A mocked provider does not report
  replacements, so what forces one is taken from the provider source at
  v6.57.1, not from a test. Not checked against AWS in particular: that the
  `route53:ChangeResourceRecordSetsRecordTypes` condition in
  `deployer_requirements` admits the provider's requests; that a name in
  certificates in two Regions gets the same record (documented; if not, the
  second certificate's validation fails at once, naming the missing record);
  that a Private CA in another Region than the certificate can issue it; and
  how CloudFront treats a private certificate.
- **Export is replaced, not updated.** The CertificateOptions reference says
  export cannot change after creation; the UpdateCertificateOptions reference
  says it can. The module takes the safe reading and replaces.
- **Certificate transparency logging is not an input.** AWS no longer offers
  the opt-out: every public certificate is logged, so every name in it is
  public ([CertificateOptions](https://docs.aws.amazon.com/acm/latest/APIReference/API_CertificateOptions.html)).
  Do not put an internal host name in a public certificate.
- **Not offered:** importing certificates ([`modules/acm-import`](../acm-import)),
  email and HTTP validation, Amazon N2 certificates (`RootHierarchyType`), the
  per-name `validation_option`, and `early_renewal_duration` for private
  certificates.
- **Commercial partition.** `for_cloudfront` means us-east-1; CloudFront in
  other partitions is not modelled.

## Versioning and support

Semantic versioning, tags `acm-vX.Y.Z`. Breaking: removed or renamed inputs and
outputs, new required inputs, changed defaults, an update that becomes a
replacement, an address change, a raised Terraform or provider floor. A
deprecated input keeps working, with a warning in its description, for at
least one minor release before a major removes it. `moved` blocks are never
deleted, so a workspace can skip versions.
Supported: Terraform 1.9 to latest; `hashicorp/aws` 6.57.1 to the newest 6.x.
[CHANGELOG.md](CHANGELOG.md), [COSTS.md](COSTS.md).
