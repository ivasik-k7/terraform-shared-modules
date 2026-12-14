# Resources: what callers wire to their other resources.

output "distribution" {
  description = "The distribution: id, arn, domain_name (dxxxx.cloudfront.net) and hosted_zone_id (for Route 53 alias records). arn is what modules/s3 takes in cloudfront_distribution_arns."
  value = !local.create ? null : {
    id             = local.distribution_id
    arn            = local.distribution_arn
    domain_name    = one(aws_cloudfront_distribution.this[*].domain_name)
    hosted_zone_id = one(aws_cloudfront_distribution.this[*].hosted_zone_id)
  }
}

output "alias_records" {
  description = "One Route 53 alias record per alias and address family, keyed \"<alias>/A\" and \"<alias>/AAAA\" (AAAA only with ipv6_enabled), each { name, type, alias = { name, zone_id, evaluate_target_health = false } }: modules/route53 takes the map as records. Route 53 does not evaluate CloudFront target health."
  value = !local.create ? null : merge([for a in var.aliases : {
    for t in(var.ipv6_enabled ? ["A", "AAAA"] : ["A"]) : "${a}/${t}" => {
      name = a
      type = t
      alias = {
        name                   = one(aws_cloudfront_distribution.this[*].domain_name)
        zone_id                = one(aws_cloudfront_distribution.this[*].hosted_zone_id)
        evaluate_target_health = false
      }
    }
  }]...)
}

output "key_value_store" {
  description = "The release key value store, { arn, id, name }, or null without release routing. CI writes a micro-frontend's version to it; see deployment_policy."
  value = !local.create || !local.kvs_enabled ? null : {
    arn  = local.kvs_arn
    id   = one(aws_cloudfront_key_value_store.this[*].id)
    name = var.name
  }
}

output "router_function_arn" {
  description = "ARN of the router function, or null when no behavior sets spa_index or release_key."
  value       = one(aws_cloudfront_function.router[*].arn)
}

output "policy_ids" {
  description = "Policy IDs per behavior key: { cache, origin_request, response_headers }, resolving presets and managed names to the IDs the distribution uses."
  value = !local.create ? null : { for k in keys(var.behaviors) : k => {
    cache            = local.cache_policy_ids[k]
    origin_request   = local.origin_request_policy_ids[k]
    response_headers = local.response_headers_policy_ids[k]
  } }
}

output "access_log_group_name" {
  description = "Name of the access log group in us-east-1, or null unless logging.destination = cloudwatch. Query it with CloudWatch Logs Insights in us-east-1."
  value       = one(aws_cloudwatch_log_group.access[*].name)
}

# Contracts: facts another team acts on, as data rather than prose.

output "deployment_policy" {
  description = "Per behavior that serves an S3 origin, the deployment contract for that micro-frontend's pipeline: iam_policy (least privilege: write and delete objects under its own prefix only, list that prefix, invalidate this distribution, and with release routing read and update the key value store), bucket, prefix, path (viewer path for invalidations), release_key and key_value_store_arn. The key value store has no per-key IAM condition, so a pipeline allowed to update it can update every key."
  value = !local.create ? null : { for k, o in local.deployable : k => {
    bucket              = var.origins[o].bucket_name
    prefix              = local.deploy_prefix[k]
    path                = local.behavior_prefix[k] == "" ? "/*" : "${local.behavior_prefix[k]}*"
    distribution_id     = local.distribution_id
    release_key         = var.behaviors[k].release_key
    key_value_store_arn = var.behaviors[k].release_key != "" ? local.kvs_arn : null
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [
          {
            Sid      = "WriteOwnPrefix"
            Effect   = "Allow"
            Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
            Resource = "arn:${local.partition}:s3:::${var.origins[o].bucket_name}/${local.deploy_prefix[k]}*"
          },
          merge(
            {
              Sid      = "ListOwnPrefix"
              Effect   = "Allow"
              Action   = "s3:ListBucket"
              Resource = "arn:${local.partition}:s3:::${var.origins[o].bucket_name}"
            },
            local.deploy_prefix[k] == "" ? {} : { Condition = { StringLike = { "s3:prefix" = ["${local.deploy_prefix[k]}*"] } } },
          ),
          {
            Sid      = "Invalidate"
            Effect   = "Allow"
            Action   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
            Resource = local.distribution_arn
          },
        ],
        var.behaviors[k].release_key == "" ? [] : [{
          Sid      = "Release"
          Effect   = "Allow"
          Action   = ["cloudfront-keyvaluestore:DescribeKeyValueStore", "cloudfront-keyvaluestore:GetKey", "cloudfront-keyvaluestore:UpdateKeys"]
          Resource = local.kvs_arn
        }],
        var.origins[o].kms_key_arn == "" ? [] : [{
          Sid       = "EncryptObjects"
          Effect    = "Allow"
          Action    = ["kms:GenerateDataKey", "kms:Decrypt"]
          Resource  = var.origins[o].kms_key_arn
          Condition = { StringEquals = { "kms:ViaService" = "s3.${local.bucket_region[o]}.${local.dns_suffix}" } }
        }],
      )
    })
  } }
}

output "origin_bucket_policy_requirements" {
  description = "Per origin bucket, the statement its bucket policy needs so this distribution can read through origin access control: s3:GetObject under each origin path, for cloudfront.amazonaws.com, conditioned on this distribution's ARN. modules/s3 writes it itself from cloudfront_distribution_arns; use this for buckets it does not manage. The ARN is known after the first apply."
  value = !local.create ? null : { for b in local.origin_buckets : b => {
    bucket = b
    statement = {
      Sid       = "CloudFrontOriginAccessControl"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = local.bucket_read_resources[b]
      Condition = { StringEquals = { "AWS:SourceArn" = local.distribution_arn } }
    }
  } }
}

output "log_bucket_policy_requirements" {
  description = "With logging.destination = s3, the statement the log bucket's policy needs for vended log delivery (AWS adds it itself only when the deployer may change the bucket policy, and a Terraform-managed policy removes it again on the next apply). Null otherwise."
  value = !local.create || !local.log_to_s3 ? null : {
    bucket_arn = var.logging.bucket_arn
    statement = {
      Sid       = "CloudFrontAccessLogDelivery"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = local.log_object_resource
      Condition = {
        StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control", "aws:SourceAccount" = local.account_id }
        ArnLike      = { "aws:SourceArn" = local.delivery_source_arn }
      }
    }
  }
}

output "kms_key_policy_requirements" {
  description = "What each customer managed key's policy has to allow, in contract version 2: key, sid, principals = { services, arns, roles }, actions, conditions = [{ test, variable, values }], purpose. CloudFront reading SSE-KMS origins (conditioned on the distribution ARN, known after the first apply), CloudWatch Logs encrypting the access log group, log delivery writing to an SSE-KMS log bucket. Empty when no key is involved."
  value       = !local.create ? null : local.kms_requirements
}

output "deployer_requirements" {
  description = "IAM the principal running Terraform needs besides managing the module's own resources: the vended log delivery permissions CloudWatch Logs documents for the chosen destination (including the resource policy calls through which AWS lets delivery.logs.amazonaws.com write), and the key value store calls that seed release keys. Attach iam_policy to the HCP Terraform plan and apply roles."
  value = !local.create ? null : {
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        # https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AWS-logs-infrastructure-V2-CloudWatchLogs.html
        !local.logging_on ? [] : [
          {
            Sid    = "LogDelivery"
            Effect = "Allow"
            Action = [
              "logs:GetDelivery", "logs:GetDeliverySource", "logs:PutDeliveryDestination", "logs:GetDeliveryDestinationPolicy",
              "logs:DeleteDeliverySource", "logs:PutDeliveryDestinationPolicy", "logs:CreateDelivery", "logs:GetDeliveryDestination",
              "logs:PutDeliverySource", "logs:DeleteDeliveryDestination", "logs:DeleteDeliveryDestinationPolicy", "logs:DeleteDelivery",
              "logs:UpdateDeliveryConfiguration",
            ]
            Resource = [
              "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:delivery:*",
              "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:delivery-source:*",
              "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:delivery-destination:*",
            ]
          },
          {
            Sid      = "DescribeLogDelivery"
            Effect   = "Allow"
            Action   = ["logs:DescribeDeliveryDestinations", "logs:DescribeDeliverySources", "logs:DescribeDeliveries", "logs:DescribeConfigurationTemplates"]
            Resource = ["*"]
          },
        ],
        !local.log_to_cloudwatch ? [] : [{
          Sid      = "LogGroupResourcePolicy"
          Effect   = "Allow"
          Action   = ["logs:PutResourcePolicy", "logs:DescribeResourcePolicies", "logs:DescribeLogGroups"]
          Resource = "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:*"
        }],
        # https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AWS-logs-infrastructure-V2-S3.html
        !local.log_to_s3 ? [] : [{
          Sid      = "LogBucketPolicy"
          Effect   = "Allow"
          Action   = ["s3:GetBucketPolicy", "s3:PutBucketPolicy"]
          Resource = var.logging.bucket_arn
        }],
        length(var.release_versions) == 0 ? [] : [{
          Sid      = "SeedReleaseKeys"
          Effect   = "Allow"
          Action   = ["cloudfront-keyvaluestore:DescribeKeyValueStore", "cloudfront-keyvaluestore:GetKey", "cloudfront-keyvaluestore:ListKeys", "cloudfront-keyvaluestore:PutKey", "cloudfront-keyvaluestore:DeleteKey"]
          Resource = "arn:${local.partition}:cloudfront::${local.account_id}:key-value-store/*"
        }],
      )
    })
  }
}

output "governance" {
  description = "The posture as data: assert on it in tests, diff it in a change review."
  value = !local.create ? null : {
    price_class                = var.price_class
    http_version               = var.http_version
    ipv6_enabled               = var.ipv6_enabled
    viewer_security_policy     = var.certificate_arn != "" ? var.minimum_protocol_version : "TLSv1"
    custom_certificate         = var.certificate_arn != ""
    aliases                    = var.aliases
    web_acl                    = var.web_acl_arn != ""
    geo_restriction            = var.geo_restriction.type
    access_logging             = var.logging.destination
    log_retention_days         = local.log_to_cloudwatch ? var.logging.retention_days : null
    viewer_protocol_policies   = { for k, b in var.behaviors : k => b.viewer_protocol_policy }
    response_headers_policies  = { for k, b in var.behaviors : k => b.response_headers_policy }
    cache_policies             = { for k, b in var.behaviors : k => b.cache_policy }
    origin_protocols           = { for k, o in var.origins : k => o.type == "custom" ? o.protocol_policy : (o.type == "s3" ? "s3-oac-sigv4" : "vpc") }
    origins_with_secret_header = sort(tolist(local.custom_header_origins))
    origin_shield              = sort([for k, o in var.origins : k if o.origin_shield_region != ""])
    router_behaviors           = sort(local.routed_keys)
    release_keys               = sort(local.release_keys)
    additional_metrics         = var.additional_metrics
    alarms                     = sort(keys(local.alarms))
    retain_on_delete           = var.retain_on_delete
    acknowledged_checks        = sort(var.acknowledged_checks)
  }
}

output "verify_commands" {
  description = "Checks to run from CloudShell after an apply: the deployed configuration, the response headers, that a client-side route gets the index while a missing asset does not, the release keys, and log delivery."
  value = !local.create ? null : {
    distribution  = "aws cloudfront get-distribution --id ${coalesce(local.distribution_id, "<id>")} --query 'Distribution.{Status:Status,Domain:DomainName,Aliases:DistributionConfig.Aliases.Items,WebACL:DistributionConfig.WebACLId,TLS:DistributionConfig.ViewerCertificate.MinimumProtocolVersion,HTTP:DistributionConfig.HttpVersion}'"
    headers       = "curl -sSI https://${local.viewer_host}/"
    spa_route     = "curl -sS -o /dev/null -w '%%{http_code} %%{content_type}\\n' https://${local.viewer_host}/a/client/route   # expect 200 text/html when spa_index is set on the default behavior"
    missing_asset = "curl -sS -o /dev/null -w '%%{http_code}\\n' https://${local.viewer_host}/no-such-asset-${var.name}.js   # expect 403 or 404, never 200"
    release_keys  = local.kvs_enabled ? "aws cloudfront-keyvaluestore list-keys --kvs-arn ${coalesce(local.kvs_arn, "<kvs-arn>")}" : null
    access_logs   = local.logging_on ? "aws logs describe-deliveries --region ${local.global_region} --query 'deliveries[?deliverySourceName==`${local.delivery_source_name}`]'" : null
  }
}
