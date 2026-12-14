# Warnings a reviewer should see; silent under create = false and once acknowledged.

locals {
  ack_hint          = "Acknowledge it with acknowledged_checks if this is intended."
  exportable_public = [for k in local.public_keys : k if local.certificates[k].exportable]
}

check "private_keys_stay_in_aws" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "private_keys_stay_in_aws") ? true : length(local.exportable_public) == 0)
    error_message = "certificates ${join(", ", local.exportable_public)} are exportable: any principal allowed acm:ExportCertificate on them can take the private key out of AWS, and every copy has to be exported again after each renewal. ${local.ack_hint}"
  }
}
