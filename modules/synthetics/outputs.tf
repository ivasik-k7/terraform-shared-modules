# Resources: what callers wire to their other resources.

output "canaries" {
  description = "Per key of var.canaries: name, arn, id, region, kind, runtime_version, role_arn, artifact_location (s3://bucket/prefix), log_group (null until the canary exists, or with logs.managed = false) and alarms (success and duration alarm names, null when not created)."
  value = !local.create ? null : { for k, c in local.canaries : k => {
    name              = local.canary_names[k]
    arn               = aws_synthetics_canary.this[k].arn
    id                = aws_synthetics_canary.this[k].id
    region            = local.canary_regions[k]
    kind              = c.kind
    runtime_version   = local.runtimes[k]
    role_arn          = aws_iam_role.canary[k].arn
    artifact_location = "s3://${local.artifact_bucket}/${local.artifact_prefixes[k]}"
    log_group         = try(aws_cloudwatch_log_group.canary[k].name, null)
    alarms = {
      success  = try(aws_cloudwatch_metric_alarm.success[k].alarm_name, null)
      duration = try(aws_cloudwatch_metric_alarm.duration[k].alarm_name, null)
    }
  } }
}

output "group" {
  description = "The Synthetics group: name, arn, id. Null with group = false."
  value = !local.create || !var.group ? null : {
    name = aws_synthetics_group.this[0].name
    arn  = aws_synthetics_group.this[0].arn
    id   = aws_synthetics_group.this[0].group_id
  }
}

output "artifact_bucket" {
  description = "Where artifacts go: name, arn, region, and managed (true when this module created the bucket)."
  value = !local.create ? null : {
    name    = local.artifact_bucket
    arn     = local.bucket_arn
    region  = local.bucket_region
    managed = local.create_bucket
  }
}

# Contracts: facts another team acts on, as data rather than prose.

output "artifact_bucket_requirements" {
  description = "For the owner of artifacts.bucket_name (null when the module creates the bucket): policy_statements in modules/s3's policy_statements shape (needed when the bucket is in another account, or its policy denies by default), lifecycle (expire each canary's prefix after expiration_days: nothing else deletes artifacts), and encryption (the bucket's policy must allow this mode and key)."
  value = !local.create || local.create_bucket ? null : {
    bucket = local.artifact_bucket
    policy_statements = [
      {
        sid        = "SyntheticsWriteArtifacts"
        effect     = "Allow"
        principals = { AWS = sort(values(local.role_arns)) }
        actions    = ["s3:PutObject", "s3:GetObject"]
        resources  = sort([for k in keys(local.canaries) : "${local.bucket_arn}/${local.artifact_prefixes[k]}/*"])
        conditions = []
      },
      {
        sid        = "SyntheticsLocateBucket"
        effect     = "Allow"
        principals = { AWS = sort(values(local.role_arns)) }
        actions    = ["s3:GetBucketLocation"]
        resources  = [local.bucket_arn]
        conditions = []
      },
    ]
    lifecycle  = { prefixes = sort([for k in keys(local.canaries) : "${local.artifact_prefixes[k]}/"]), expiration_days = local.artifact_expiry }
    encryption = var.artifacts.kms_key_arn != "" ? { mode = "SSE_KMS", kms_key_arn = var.artifacts.kms_key_arn } : { mode = "SSE_S3", kms_key_arn = null }
  }
}

output "kms_key_policy_requirements" {
  description = "What customer managed keys' policies must allow, in contract version 2: key, sid, principals = { services, arns, roles }, actions, conditions = [{ test, variable, values }], purpose. Known at plan. The canary roles also carry the artifact key grant in their own policy, which is enough while the key policy delegates to IAM. Null without keys."
  value = !local.create ? null : (length(concat(
    var.artifacts.kms_key_arn == "" ? [] : [1],
    [for r in keys(var.logs.kms_key_arns) : 1],
    )) == 0 ? null : concat(
    var.artifacts.kms_key_arn == "" ? [] : [{
      key        = var.artifacts.kms_key_arn
      sid        = "SyntheticsArtifacts"
      principals = { services = [], arns = sort(values(local.role_arns)), roles = [] }
      actions    = ["kms:GenerateDataKey", "kms:Decrypt"]
      conditions = [{ test = "StringEquals", variable = "kms:ViaService", values = ["s3.${local.bucket_region}.amazonaws.com"] }]
      purpose    = "The canary roles write SSE-KMS artifacts to S3 (and read them back for visual monitoring). Without it every run fails to upload its artifacts. People who open artifacts in the console need kms:Decrypt too."
    }],
    [for r in sort(keys(var.logs.kms_key_arns)) : {
      key        = var.logs.kms_key_arns[r]
      sid        = "SyntheticsLogGroups${replace(title(replace(r, "-", " ")), " ", "")}"
      principals = { services = ["logs.${r}.amazonaws.com"], arns = [], roles = [] }
      actions    = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
      conditions = [{ test = "ArnLike", variable = "kms:EncryptionContext:aws:logs:arn", values = sort([for k in keys(local.canaries) : "arn:${local.partition}:logs:${local.canary_regions[k]}:${local.account_id}:log-group:/aws/lambda/cwsyn-${local.canary_names[k]}-*" if local.canary_regions[k] == r]) }]
      purpose    = "CloudWatch Logs encrypts the canaries' log groups. Without it creating the log groups fails."
    }],
  ))
}

output "network_contract" {
  description = "Per canary in a VPC: what its subnets must reach. Without a NAT gateway the canary needs the interface endpoint for CloudWatch (metrics) and the S3 gateway endpoint (artifacts) in its Region, plus HTTPS to every target. Null without VPC canaries."
  value = !local.create || length([for k in keys(local.canaries) : k if local.in_vpc[k]]) == 0 ? null : { for k, c in local.canaries : k => {
    region              = local.canary_regions[k]
    subnet_ids          = sort(c.vpc_subnet_ids)
    security_group_ids  = sort(c.vpc_security_group_ids)
    interface_endpoints = ["com.amazonaws.${local.canary_regions[k]}.monitoring"]
    gateway_endpoints   = ["com.amazonaws.${local.canary_regions[k]}.s3"]
    egress_https_to     = sort(distinct([for u in concat(c.urls, c.shell_url == "" ? [] : [c.shell_url], values(c.remote_entries), [for r in values(c.requests) : r.url]) : regex("^https?://([^/:]+)", u)[0]]))
    also                = concat(length(c.secret_arns) > 0 ? ["Secrets Manager in the secrets' Region (NAT or its interface endpoint)"] : [], c.active_tracing ? ["AWS X-Ray (NAT or its interface endpoint)"] : [])
    dns                 = "The VPC needs DNS resolution and DNS hostnames enabled."
  } if local.in_vpc[k] }
}

output "deployer_requirements" {
  description = "IAM the principal running Terraform needs for this module, as an identity policy (attach iam_policy to the HCP Terraform apply role). CreateCanary creates the canary's Lambda function and layers with the caller's permissions, so the Lambda statements are the deployer's, not the canary's."
  value = !local.create ? null : {
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [
          {
            # The AWS managed policy grants synthetics:* on *; resource-level scoping is not relied on here.
            Sid    = "ManageCanaries"
            Effect = "Allow"
            Action = [
              "synthetics:CreateCanary", "synthetics:UpdateCanary", "synthetics:DeleteCanary", "synthetics:StartCanary", "synthetics:StopCanary",
              "synthetics:GetCanary", "synthetics:GetCanaryRuns", "synthetics:DescribeCanaries", "synthetics:TagResource", "synthetics:UntagResource",
              "synthetics:ListTagsForResource", "synthetics:CreateGroup", "synthetics:DeleteGroup", "synthetics:GetGroup", "synthetics:AssociateResource",
              "synthetics:DisassociateResource", "synthetics:ListGroupResources",
            ]
            Resource = "*"
          },
          {
            Sid    = "CanaryFunctions"
            Effect = "Allow"
            Action = [
              "lambda:CreateFunction", "lambda:AddPermission", "lambda:PublishVersion", "lambda:UpdateFunctionCode", "lambda:UpdateFunctionConfiguration",
              "lambda:GetFunctionConfiguration", "lambda:GetFunction", "lambda:DeleteFunction", "lambda:ListTags", "lambda:TagResource", "lambda:UntagResource",
            ]
            Resource = sort([for k in keys(local.canaries) : "arn:${local.partition}:lambda:${local.canary_regions[k]}:${local.account_id}:function:cwsyn-${local.canary_names[k]}-*"])
          },
          {
            Sid      = "CanaryLayers"
            Effect   = "Allow"
            Action   = ["lambda:GetLayerVersion", "lambda:PublishLayerVersion", "lambda:DeleteLayerVersion"]
            Resource = ["arn:${local.partition}:lambda:*:*:layer:cwsyn-*", "arn:${local.partition}:lambda:*:*:layer:Synthetics:*", "arn:${local.partition}:lambda:*:*:layer:Synthetics_Selenium:*", "arn:${local.partition}:lambda:*:*:layer:AWS-CW-Synthetics*:*"]
          },
          {
            Sid       = "PassCanaryRoles"
            Effect    = "Allow"
            Action    = ["iam:PassRole"]
            Resource  = sort(values(local.role_arns))
            Condition = { StringEquals = { "iam:PassedToService" = ["lambda.amazonaws.com", "synthetics.amazonaws.com"] } }
          },
          {
            Sid    = "ManageCanaryRoles"
            Effect = "Allow"
            Action = [
              "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole", "iam:UpdateAssumeRolePolicy", "iam:PutRolePolicy",
              "iam:GetRolePolicy", "iam:DeleteRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole",
            ]
            Resource = sort(values(local.role_arns))
          },
          {
            Sid    = "ManageLogGroups"
            Effect = "Allow"
            Action = [
              "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy", "logs:AssociateKmsKey",
              "logs:DisassociateKmsKey", "logs:TagResource", "logs:UntagResource", "logs:ListTagsForResource",
            ]
            Resource = sort([for k in keys(local.canaries) : "arn:${local.partition}:logs:${local.canary_regions[k]}:${local.account_id}:log-group:/aws/lambda/cwsyn-${local.canary_names[k]}-*"])
          },
          {
            Sid      = "ReadLogGroups"
            Effect   = "Allow"
            Action   = ["logs:DescribeLogGroups"]
            Resource = "*"
          },
          {
            Sid      = "ManageAlarms"
            Effect   = "Allow"
            Action   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:DescribeAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource"]
            Resource = sort(distinct([for k in keys(local.canaries) : "arn:${local.partition}:cloudwatch:${local.canary_regions[k]}:${local.account_id}:alarm:synthetics-${var.name}-*"]))
          },
        ],
        [for s in [
          {
            Sid    = "ManageArtifactBucket"
            Effect = "Allow"
            Action = [
              "s3:CreateBucket", "s3:DeleteBucket", "s3:ListBucket", "s3:GetBucket*", "s3:PutBucket*", "s3:DeleteBucketPolicy",
              "s3:GetAccelerateConfiguration", "s3:GetEncryptionConfiguration", "s3:PutEncryptionConfiguration", "s3:GetLifecycleConfiguration",
              "s3:PutLifecycleConfiguration", "s3:GetReplicationConfiguration",
            ]
            Resource = local.bucket_arn
          },
        ] : s if local.create_bucket],
        [for s in [
          {
            Sid      = "EmptyArtifactBucket"
            Effect   = "Allow"
            Action   = ["s3:ListBucketVersions", "s3:DeleteObject", "s3:DeleteObjectVersion"]
            Resource = [local.bucket_arn, "${local.bucket_arn}/*"]
          },
        ] : s if local.create_bucket ? var.artifacts.force_destroy : false],
        [for s in [
          {
            Sid      = "ReadNetwork"
            Effect   = "Allow"
            Action   = ["ec2:DescribeVpcs", "ec2:DescribeSubnets", "ec2:DescribeSecurityGroups"]
            Resource = "*"
          },
        ] : s if anytrue(values(local.in_vpc))],
      )
    })
  }
}

output "governance" {
  description = "The posture as data: assert on it in tests, diff it in a change review. runs_per_month is 30 days of the rate (null for cron and run-once); each run is billed."
  value = !local.create ? null : {
    canaries = { for k, c in local.canaries : k => {
      kind            = c.kind
      region          = local.canary_regions[k]
      runtime_version = local.runtimes[k]
      schedule        = c.schedule
      runs_per_month  = local.rate_seconds[k] > 0 ? floor(2592000 / local.rate_seconds[k]) * (1 + c.retries) : null
      started         = c.start
      in_vpc          = local.in_vpc[k]
      active_tracing  = c.active_tracing
      code            = contains(keys(local.packaged), k) ? (c.kind == "script" ? "packaged_file" : "generated") : "s3"
      success_alarm   = contains(keys(local.success_alarms), k) ? c.alarm_severity : null
      duration_alarm  = contains(keys(local.duration_alarms), k) ? c.duration_alarm_severity : null
      reads_secrets   = length(c.secret_arns) > 0
    } }
    artifacts = {
      bucket_managed         = local.create_bucket
      encryption             = var.artifacts.kms_key_arn != "" ? "SSE_KMS" : "SSE_S3"
      success_retention_days = var.artifacts.success_retention_days
      failure_retention_days = var.artifacts.failure_retention_days
      expiration_days        = local.artifact_expiry
    }
    logs = {
      managed        = var.logs.managed
      retention_days = var.logs.managed ? var.logs.retention_days : null
      customer_keys  = sort(keys(var.logs.kms_key_arns))
    }
    alarms              = local.alarms_on
    group               = var.group
    acknowledged_checks = sort(var.acknowledged_checks)
  }
}

output "verify_commands" {
  description = "AWS CLI commands to run from CloudShell after an apply, per canary: its state and the last runs with their failure reasons."
  value = !local.create ? null : { for k in keys(local.canaries) : k => {
    state = "aws synthetics get-canary --region ${local.canary_regions[k]} --name ${local.canary_names[k]} --query 'Canary.{State:Status.State,Reason:Status.StateReason,Runtime:RuntimeVersion,Engine:EngineArn}'"
    runs  = "aws synthetics get-canary-runs --region ${local.canary_regions[k]} --name ${local.canary_names[k]} --max-results 10 --query 'CanaryRuns[].[Timeline.Started,Status.State,Status.StateReason]' --output table"
  } }
}
