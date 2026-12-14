locals {
  # The statements AWS documents for a canary role, scoped to this canary's prefix and log groups.
  # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries_CanaryPermissions.html
  role_policies = { for k, c in local.canaries : k => jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "WriteArtifacts"
          Effect   = "Allow"
          Action   = ["s3:PutObject", "s3:GetObject"]
          Resource = "${local.bucket_arn}/${local.artifact_prefixes[k]}/*"
        },
        {
          Sid      = "LocateArtifactBucket"
          Effect   = "Allow"
          Action   = ["s3:GetBucketLocation"]
          Resource = local.bucket_arn
        },
        {
          # ListAllMyBuckets has no resource-level permissions.
          Sid      = "ListBuckets"
          Effect   = "Allow"
          Action   = ["s3:ListAllMyBuckets"]
          Resource = "*"
        },
        {
          Sid      = "WriteLogs"
          Effect   = "Allow"
          Action   = var.logs.managed ? ["logs:CreateLogStream", "logs:PutLogEvents"] : ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
          Resource = "arn:${local.partition}:logs:${local.canary_regions[k]}:${local.account_id}:log-group:/aws/lambda/cwsyn-${local.canary_names[k]}-*"
        },
        {
          Sid       = "PublishMetrics"
          Effect    = "Allow"
          Action    = ["cloudwatch:PutMetricData"]
          Resource  = "*"
          Condition = { StringEquals = { "cloudwatch:namespace" = "CloudWatchSynthetics" } }
        },
      ],
      var.artifacts.kms_key_arn == "" ? [] : [{
        Sid       = "EncryptArtifacts"
        Effect    = "Allow"
        Action    = ["kms:GenerateDataKey", "kms:Decrypt"]
        Resource  = var.artifacts.kms_key_arn
        Condition = { StringEquals = { "kms:ViaService" = "s3.${local.bucket_region}.amazonaws.com" } }
      }],
      !c.active_tracing ? [] : [{
        Sid      = "Tracing"
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments"]
        Resource = "*"
      }],
      !local.in_vpc[k] ? [] : [{
        # Lambda manages the ENIs; these actions take no resource-level permissions.
        Sid      = "VpcNetworkInterfaces"
        Effect   = "Allow"
        Action   = ["ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces", "ec2:DeleteNetworkInterface"]
        Resource = "*"
      }],
      length(c.secret_arns) == 0 ? [] : [{
        Sid      = "ReadSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = sort(c.secret_arns)
      }],
    )
  }) }
}

resource "aws_iam_role" "canary" {
  for_each = local.canaries

  name                 = local.role_names[each.key]
  description          = "Runs Synthetics canary ${local.canary_names[each.key]}"
  permissions_boundary = var.role_permissions_boundary_arn != "" ? var.role_permissions_boundary_arn : null

  # The trust policy AWS documents for a canary role has no Condition element.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "LambdaExecution"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = merge(var.tags, each.value.tags, local.module_tags)
}

resource "aws_iam_role_policy" "canary" {
  for_each = local.canaries

  name   = "canary"
  role   = aws_iam_role.canary[each.key].id
  policy = local.role_policies[each.key]
}
