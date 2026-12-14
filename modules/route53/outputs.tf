# Resources: what callers wire to their other resources.

output "zones" {
  description = "Per key of var.zones: id, arn, name, name_servers (sorted), primary_name_server, private. A public zone answers only once its parent delegates to name_servers (output.parent_zone_requirements)."
  value = !local.create ? null : { for k, z in merge(aws_route53_zone.public, aws_route53_zone.private) : k => {
    id                  = z.zone_id
    arn                 = z.arn
    name                = local.zone_names[k]
    name_servers        = z.name_servers
    primary_name_server = z.primary_name_server
    private             = contains(keys(local.private_zones), k)
  } }
}

output "records" {
  description = "Per key of var.records: fqdn, type and zone_id, the zone the record went into."
  value = !local.create ? null : { for k, r in aws_route53_record.this : k => {
    fqdn    = r.fqdn
    type    = r.type
    zone_id = r.zone_id
  } }
}

output "acm_validation" {
  description = "Per validated domain of var.acm_validation_records: the CNAME's fqdn, the zone it went into, and the first certificate key that needs it."
  value = !local.create ? null : { for d, r in aws_route53_record.acm_validation : d => {
    fqdn        = r.fqdn
    zone_id     = r.zone_id
    certificate = local.acm_records[d].certificate
  } }
}

output "health_checks" {
  description = "Per key of var.health_checks: id (for records in other workspaces) and arn. Their metrics are in us-east-1, namespace AWS/Route53, dimension HealthCheckId."
  value       = !local.create ? null : { for k, h in merge(aws_route53_health_check.this, aws_route53_health_check.calculated) : k => { id = h.id, arn = h.arn } }
}

output "query_log_groups" {
  description = "Per logged public zone: the log group's name and arn, in us-east-1. Query them with Logs Insights there."
  value = !local.create ? null : { for k, g in aws_cloudwatch_log_group.query : k => {
    name   = g.name
    arn    = g.arn
    region = local.metrics_region
  } }
}

output "dnssec" {
  description = "Per zone with key_signing_keys: signing (SIGNING or NOT_SIGNING) and, per KSK, status, key_tag, ds_record and dnskey_record."
  value = !local.create ? null : { for k, z in local.dnssec_zones : k => {
    signing = aws_route53_hosted_zone_dnssec.this[k].signing_status
    key_signing_keys = { for n in keys(z.key_signing_keys) : n => {
      status        = aws_route53_key_signing_key.this["${k}/${n}"].status
      key_tag       = aws_route53_key_signing_key.this["${k}/${n}"].key_tag
      ds_record     = aws_route53_key_signing_key.this["${k}/${n}"].ds_record
      dnskey_record = aws_route53_key_signing_key.this["${k}/${n}"].dnskey_record
    } }
  } }
}

# Contracts: facts another team acts on, as data rather than prose.

output "parent_zone_requirements" {
  description = "For each public zone without parent (whose delegation someone else writes): the NS record, and for a signing zone the DS record, the parent zone's owner or the domain's registrar must publish. Until the NS record is there, the zone answers nobody. Publish DS only after signing is on, and remove it (waiting out its TTL) before turning signing off; otherwise validating resolvers reject the zone."
  value = !local.create ? null : { for k, z in local.public_zones : k => {
    name = local.zone_names[k]
    ns = {
      type    = "NS"
      ttl     = var.delegation_ttl
      records = aws_route53_zone.public[k].name_servers
    }
    ds = !contains(keys(local.signing_zones), k) ? null : {
      type    = "DS"
      ttl     = var.delegation_ttl
      records = [for n, s in z.key_signing_keys : aws_route53_key_signing_key.this["${k}/${n}"].ds_record if s.active]
    }
  } if z.parent == "" }
}

output "vpc_association_requirements" {
  description = "For each cross_account_vpcs entry, keyed <zone>/<vpc>: what the VPC's owner runs in its own account to finish the association this module authorized. After it, AWS recommends removing the entry (the authorization) here; the association stays."
  value = !local.create ? null : { for k, v in local.cross_account_vpcs : k => {
    zone_id    = aws_route53_zone.private[v.zone].zone_id
    zone_name  = local.zone_names[v.zone]
    vpc_id     = v.vpc_id
    vpc_region = aws_route53_vpc_association_authorization.this[k].vpc_region
    cli        = "aws route53 associate-vpc-with-hosted-zone --hosted-zone-id ${aws_route53_zone.private[v.zone].zone_id} --vpc VPCRegion=${aws_route53_vpc_association_authorization.this[k].vpc_region},VPCId=${v.vpc_id}"
    terraform  = "resource \"aws_route53_zone_association\" \"${replace(k, "/[^A-Za-z0-9_]/", "_")}\" {\n  zone_id    = \"${aws_route53_zone.private[v.zone].zone_id}\"\n  vpc_id     = \"${v.vpc_id}\"\n  vpc_region = \"${aws_route53_vpc_association_authorization.this[k].vpc_region}\"\n}"
  } }
}

output "query_logging_resource_policy" {
  description = "The CloudWatch Logs resource policy (us-east-1) that lets Route 53 write the query logs: written by this module, or, with query_logging.resource_policy = false, what the account's existing policy must allow. Null without logged zones."
  value = !local.create ? null : (length(local.logged_zones) == 0 ? null : {
    region       = local.metrics_region
    name         = local.query_log_policy_name
    managed_here = var.query_logging.resource_policy
    policy       = local.query_log_policy
  })
}

output "kms_key_policy_requirements" {
  description = "What each customer managed key's policy has to allow, in contract version 2 (modules/kms compiles it): key, sid, principals = { services, arns, roles }, actions, conditions = [{ test, variable, values }], purpose. DNSSEC keys: dnssec-route53.amazonaws.com, conditioned on this account and its hosted zones (the zone IDs do not exist before the apply). The query log key: CloudWatch Logs in us-east-1, conditioned on the log groups. Known at plan, so the key owner can act before the apply."
  value = !local.create ? null : concat(
    flatten([for k in local.dnssec_keys : [
      {
        key        = k
        sid        = "Route53Dnssec${substr(sha1(k), 0, 8)}"
        principals = { services = ["dnssec-route53.amazonaws.com"], arns = [], roles = [] }
        actions    = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"]
        conditions = [
          { test = "StringEquals", variable = "aws:SourceAccount", values = [local.account_id] },
          { test = "ArnLike", variable = "aws:SourceArn", values = ["${local.zone_arn_prefix}*"] },
        ]
        purpose = "Route 53 builds the DNSSEC key-signing key on this key and signs with it. Without it, creating the KSK fails; losing it later leaves the KSK in ACTION_NEEDED and the zone failing validation."
      },
      {
        key        = k
        sid        = "Route53DnssecGrant${substr(sha1(k), 0, 8)}"
        principals = { services = ["dnssec-route53.amazonaws.com"], arns = [], roles = [] }
        actions    = ["kms:CreateGrant"]
        conditions = [{ test = "Bool", variable = "kms:GrantIsForAWSResource", values = ["true"] }]
        purpose    = "Route 53 creates a grant on the key for DNSSEC signing, as AWS documents it."
      },
    ]]),
    var.query_logging.kms_key_arn == "" ? [] : length(local.logged_zones) == 0 ? [] : [{
      key        = var.query_logging.kms_key_arn
      sid        = "Route53QueryLogGroups"
      principals = { services = ["logs.${local.metrics_region}.amazonaws.com"], arns = [], roles = [] }
      actions    = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
      conditions = [{ test = "ArnLike", variable = "kms:EncryptionContext:aws:logs:arn", values = [for k in sort(keys(local.logged_zones)) : local.query_log_group_arns[k]] }]
      purpose    = "CloudWatch Logs encrypts the query log groups. Without it, creating them fails."
    }],
  )
}

output "deployer_requirements" {
  description = "IAM the principal running Terraform needs for this module, as an identity policy: Route 53 zones, records, health checks, VPC associations, DNSSEC and query logging; with query logging, the log groups and resource policy in us-east-1; with alarms, the alarms. Zone and health check IDs are assigned at creation, so those statements cover hostedzone/* and healthcheck/*. Attach iam_policy to the HCP Terraform apply role."
  value = !local.create ? null : {
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [
          {
            Sid      = "Route53Read"
            Effect   = "Allow"
            Action   = ["route53:Get*", "route53:List*"]
            Resource = "*"
          },
          {
            # CreateHostedZone and CreateHealthCheck take no resource.
            # https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonroute53.html
            Sid      = "CreateZonesAndHealthChecks"
            Effect   = "Allow"
            Action   = ["route53:CreateHostedZone", "route53:CreateHealthCheck"]
            Resource = "*"
          },
          {
            Sid    = "ManageZones"
            Effect = "Allow"
            Action = [
              "route53:ChangeResourceRecordSets", "route53:ChangeTagsForResource", "route53:DeleteHostedZone",
              "route53:UpdateHostedZoneComment", "route53:AssociateVPCWithHostedZone", "route53:DisassociateVPCFromHostedZone",
              "route53:CreateVPCAssociationAuthorization", "route53:DeleteVPCAssociationAuthorization",
              "route53:CreateQueryLoggingConfig", "route53:CreateKeySigningKey", "route53:ActivateKeySigningKey",
              "route53:DeactivateKeySigningKey", "route53:DeleteKeySigningKey", "route53:EnableHostedZoneDNSSEC",
              "route53:DisableHostedZoneDNSSEC",
            ]
            Resource = "${local.zone_arn_prefix}*"
          },
          {
            Sid      = "ManageHealthChecks"
            Effect   = "Allow"
            Action   = ["route53:UpdateHealthCheck", "route53:DeleteHealthCheck", "route53:ChangeTagsForResource"]
            Resource = "arn:${local.partition}:route53:::healthcheck/*"
          },
          {
            Sid      = "DeleteQueryLogging"
            Effect   = "Allow"
            Action   = ["route53:DeleteQueryLoggingConfig"]
            Resource = "arn:${local.partition}:route53:::queryloggingconfig/*"
          },
        ],
        # https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/access-control-managing-permissions.html
        length(local.private_zones) == 0 ? [] : [{
          Sid      = "PrivateZoneVpcs"
          Effect   = "Allow"
          Action   = ["ec2:DescribeVpcs", "ec2:DescribeRegions"]
          Resource = "*"
        }],
        length(local.logged_zones) == 0 ? [] : [
          {
            Sid    = "QueryLogGroups"
            Effect = "Allow"
            Action = [
              "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy",
              "logs:AssociateKmsKey", "logs:DisassociateKmsKey", "logs:TagResource", "logs:UntagResource", "logs:ListTagsForResource",
            ]
            Resource = [for k in sort(keys(local.logged_zones)) : local.query_log_group_arns[k]]
          },
          {
            Sid      = "QueryLogDescribe"
            Effect   = "Allow"
            Action   = ["logs:DescribeLogGroups", "logs:DescribeResourcePolicies", "logs:PutResourcePolicy", "logs:DeleteResourcePolicy"]
            Resource = ["*"]
          },
        ],
        !local.alarms_on ? [] : [{
          Sid      = "Alarms"
          Effect   = "Allow"
          Action   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:DescribeAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource"]
          Resource = "arn:${local.partition}:cloudwatch:${local.metrics_region}:${local.account_id}:alarm:${local.prefix}route53-*"
        }],
      )
    })
    dnssec_keys = length(local.dnssec_keys) == 0 ? null : "Creating a KSK makes Route 53 use the KMS keys ${join(", ", local.dnssec_keys)}; AWS documents the key policy (kms_key_policy_requirements), not the caller's own KMS permissions. Not exercised against AWS: if the apply is denied, grant the apply role kms:DescribeKey, kms:GetPublicKey and kms:CreateGrant on these keys."
  }
}

output "governance" {
  description = "The posture as data: assert on it in tests, diff it in a change review."
  value = !local.create ? null : {
    zones = { for k, z in local.zones : k => {
      name             = local.zone_names[k]
      private          = z.vpc != null
      query_logged     = contains(keys(local.logged_zones), k)
      dnssec           = contains(keys(local.signing_zones), k) ? "signing" : (contains(keys(local.dnssec_zones), k) ? "not_signing" : "none")
      delegated_here   = z.parent != ""
      force_destroy    = z.force_destroy
      vpcs             = z.vpc == null ? 0 : 1 + length(z.additional_vpcs)
      cross_account    = length(z.cross_account_vpcs)
      dnssec_alarms    = local.alarms_on ? contains(keys(local.signing_zones), k) : false
      key_signing_keys = { for n, s in z.key_signing_keys : n => s.active ? "ACTIVE" : "INACTIVE" }
    } }
    records             = local.record_zone_ref
    acm_validation      = local.acm_zone_ref
    query_log_retention = length(local.logged_zones) == 0 ? null : var.query_logging.retention_days
    query_log_key       = length(local.logged_zones) == 0 ? null : (var.query_logging.kms_key_arn != "" ? "customer" : "cloudwatch_logs_owned")
    health_checks       = { for k, h in var.health_checks : k => { type = h.type, alarmed = local.alarms_on } }
    acknowledged_checks = sort(var.acknowledged_checks)
  }
}

output "verify_commands" {
  description = "Read-only commands to run from CloudShell after an apply: zone details, records, delegation as the internet sees it (dig), DNSSEC status, query logs and health check status."
  value = !local.create ? null : {
    zones = { for k, z in merge(aws_route53_zone.public, aws_route53_zone.private) : k => "aws route53 get-hosted-zone --id ${z.zone_id}" }
    records = { for k, z in merge(aws_route53_zone.public, aws_route53_zone.private) : k => (
      "aws route53 list-resource-record-sets --hosted-zone-id ${z.zone_id} --query 'ResourceRecordSets[].[Name,Type,TTL,AliasTarget.DNSName]' --output table"
    ) }
    delegation = { for k in keys(local.public_zones) : k => "dig +short NS ${local.zone_names[k]}" }
    dnssec = { for k in keys(local.dnssec_zones) : k => join(" && ", [
      "aws route53 get-dnssec --hosted-zone-id ${aws_route53_zone.public[k].zone_id}",
      "dig +dnssec +multi DS ${local.zone_names[k]}",
      "dig +dnssec SOA ${local.zone_names[k]} | grep -E 'flags:.* ad'",
    ]) }
    query_logs = { for k in keys(local.logged_zones) : k => (
      "aws logs tail ${local.query_log_group_names[k]} --region ${local.metrics_region} --since 1h"
    ) }
    health_checks = { for k, id in local.health_check_ids : k => "aws route53 get-health-check-status --health-check-id ${id} --query 'HealthCheckObservations[].[Region,StatusReport.Status]' --output table" }
  }
}
