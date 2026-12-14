locals {
  create = var.create

  # Module keys last, so a caller's tags cannot override them.
  module_tags = {
    "ManagedBy" = "Terraform"
    "Module"    = "cloudfront"
  }
  common_tags = merge(var.tags, local.module_tags)

  # Placeholders so ARN expressions still evaluate when create = false.
  partition  = coalesce(one(data.aws_partition.current[*].partition), "aws")
  dns_suffix = coalesce(one(data.aws_partition.current[*].dns_suffix), "amazonaws.com")
  region     = coalesce(one(data.aws_region.current[*].region), "us-east-1")
  account_id = coalesce(one(data.aws_caller_identity.current[*].account_id), "000000000000")

  acknowledged = toset(var.acknowledged_checks)

  # CloudFront publishes metrics and takes vended log delivery calls only here.
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/programming-cloudwatch-metrics.html
  global_region = "us-east-1"

  distribution_arn = one(aws_cloudfront_distribution.this[*].arn)
  distribution_id  = one(aws_cloudfront_distribution.this[*].id)
  viewer_host      = length(var.aliases) > 0 ? var.aliases[0] : coalesce(one(aws_cloudfront_distribution.this[*].domain_name), "<domain>")

  # Origins

  s3_origins    = { for k, o in var.origins : k => o if o.type == "s3" }
  bucket_region = { for k, o in local.s3_origins : k => o.bucket_region != "" ? o.bucket_region : local.region }

  # The regional endpoint, built from the name the caller already has, so the
  # bucket policy can name this distribution without a dependency cycle.
  origin_domain = { for k, o in var.origins : k => o.type == "s3" ? "${o.bucket_name}.s3.${local.bucket_region[k]}.${local.dns_suffix}" : o.domain_name }

  origin_buckets = distinct([for o in values(local.s3_origins) : o.bucket_name])

  # CloudFront reads only under each origin's path.
  bucket_read_resources = { for b in local.origin_buckets : b => distinct([
    for o in values(local.s3_origins) : "arn:${local.partition}:s3:::${b}${o.origin_path}/*" if o.bucket_name == b
  ]) }

  custom_header_origins = nonsensitive(toset(keys(var.origin_custom_headers)))

  # Behaviors

  default_key = try(one([for k, b in var.behaviors : k if b.path_pattern == "*"]), "")

  # Ordered by order; the key breaks no ties because orders are unique.
  ordered_keys = [for s in sort([for k, b in var.behaviors : format("%04d:%s", b.order, k) if b.path_pattern != "*"]) : substr(s, 5, -1)]

  # "/" for the default behavior, "/a/b/" for a pattern /a/b/*, "" for any
  # other pattern (the router and deployment prefixes do not apply to it).
  behavior_prefix = { for k, b in var.behaviors : k => b.path_pattern == "*" ? "/" : (
    can(regex("^/?([A-Za-z0-9._~-]+/)+\\*$", b.path_pattern)) ? "/${trimsuffix(trimprefix(b.path_pattern, "/"), "*")}" : ""
  ) }

  targets = concat(keys(var.origins), keys(var.origin_groups))

  cache_presets = {
    immutable = {
      comment = "Hashed assets: one year unless the object says otherwise."
      min     = 0
      default = 31536000
      max     = 31536000
    }
    entry_point = {
      comment = "Entry points: at most 60 s at the edge, nothing without Cache-Control."
      min     = 0
      default = 0
      max     = 60
    }
    origin_controlled = {
      comment = "Follows each object's Cache-Control; caches nothing that has none."
      min     = 0
      default = 0
      max     = 31536000
    }
  }

  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html
  managed_cache_policies = {
    "Amplify"                                   = "2e54312d-136d-493c-8eb9-b001f22f67d2"
    "CachingDisabled"                           = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    "CachingOptimized"                          = "658327ea-f89d-4fab-a63d-7e88639e58f6"
    "CachingOptimizedForUncompressedObjects"    = "b2884449-e4de-46a7-ac36-70bc7f1ddd6d"
    "Elemental-MediaPackage"                    = "08627262-05a9-4f76-9ded-b50ca2e3a84f"
    "UseOriginCacheControlHeaders"              = "83da9c7e-98b4-4e11-a168-04f0df8e2c65"
    "UseOriginCacheControlHeaders-QueryStrings" = "4cc15a8a-d715-48a4-82b8-cc0b614638fe"
  }

  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html
  managed_origin_request_policies = {
    "AllViewer"                                   = "216adef6-5c7f-47e4-b989-5492eafa07d3"
    "AllViewerAndCloudFrontHeaders-2022-06"       = "33f36d7e-f396-46d9-90e0-52428a34d9dc"
    "AllViewerExceptHostHeader"                   = "b689b0a8-53d0-40ab-baf2-68738e2966ac"
    "CORS-CustomOrigin"                           = "59781a5b-3903-41f3-afcb-af62929ccde1"
    "CORS-S3Origin"                               = "88a5eaf4-2fd4-4709-b370-b4c650ea3fcf"
    "Elemental-MediaTailor-PersonalizedManifests" = "775133bc-15f2-49f9-abea-afb2e0bf67d2"
    "HostHeaderOnly"                              = "bf0718e1-ba1e-49d1-88b1-f726733018ae"
    "UserAgentRefererHeaders"                     = "acba4595-bd28-49b8-b9fe-13317c0390fa"
  }

  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-response-headers-policies.html
  managed_response_headers_policies = {
    "CORS-and-SecurityHeadersPolicy"                = "e61eb60c-9c35-4d20-a928-2b84e02af89c"
    "CORS-With-Preflight"                           = "5cc3b908-e619-4b99-88e5-2cf7f45965bd"
    "CORS-with-preflight-and-SecurityHeadersPolicy" = "eaab4381-ed33-4a86-88ca-d9558dc6cd63"
    "SecurityHeadersPolicy"                         = "67f7725c-6f97-4210-82d7-5512b31e9d03"
    "SimpleCORS"                                    = "60669652-455b-4ae9-85a4-c4c02393f86c"
  }

  header_presets = ["security", "security_cors"]

  # Only the presets a behavior names are created: custom cache and response
  # headers policies are limited to 20 each per account.
  used_cache_presets  = toset([for b in values(var.behaviors) : b.cache_policy if contains(keys(local.cache_presets), b.cache_policy)])
  used_header_presets = toset([for b in values(var.behaviors) : b.response_headers_policy if contains(local.header_presets, b.response_headers_policy)])

  cache_policy_ids = { for k, b in var.behaviors : k => contains(keys(local.cache_presets), b.cache_policy) ? try(aws_cloudfront_cache_policy.preset[b.cache_policy].id, null) : lookup(local.managed_cache_policies, b.cache_policy, b.cache_policy) }

  origin_request_policy_ids = { for k, b in var.behaviors : k => b.origin_request_policy == "" ? null : lookup(local.managed_origin_request_policies, b.origin_request_policy, b.origin_request_policy) }

  response_headers_policy_ids = { for k, b in var.behaviors : k => b.response_headers_policy == "" ? null : (
    contains(local.header_presets, b.response_headers_policy) ? try(aws_cloudfront_response_headers_policy.preset[b.response_headers_policy].id, null) : lookup(local.managed_response_headers_policies, b.response_headers_policy, b.response_headers_policy)
  ) }

  # Router and release routing

  routed_keys = [for k, b in var.behaviors : k if b.spa_index != "" || b.release_key != ""]

  # Longest prefix first, so /catalog/admin/ wins over /catalog/ and / last.
  route_order = [for s in sort([for k in local.routed_keys : format("%04d:%s", 1000 - length(local.behavior_prefix[k]), k)]) : substr(s, 5, -1)]

  routes = [for k in local.route_order : {
    prefix  = local.behavior_prefix[k]
    index   = var.behaviors[k].spa_index
    entries = distinct(concat(var.behaviors[k].spa_index == "" ? [] : [var.behaviors[k].spa_index], var.behaviors[k].entry_points))
    key     = var.behaviors[k].release_key
  }]

  release_keys   = distinct([for b in values(var.behaviors) : b.release_key if b.release_key != ""])
  router_enabled = length(local.routes) > 0
  kvs_enabled    = length(local.release_keys) > 0

  router_code = local.router_enabled ? templatefile("${path.module}/templates/router.js.tftpl", {
    routes = jsonencode(local.routes)
    kvs    = local.kvs_enabled
  }) : ""

  function_associations = { for k, b in var.behaviors : k => merge(
    b.function_associations,
    contains(local.routed_keys, k) ? { "viewer-request" = one(aws_cloudfront_function.router[*].arn) } : {},
  ) }

  kvs_arn = one(aws_cloudfront_key_value_store.this[*].arn)

  # Deployment contract

  # Behaviors that serve an S3 origin directly; a group target has no single bucket.
  deployable = { for k, b in var.behaviors : k => b.target_origin if contains(keys(local.s3_origins), b.target_origin) }

  # Key prefix a behavior's pipeline owns: the origin path, then the pattern's prefix.
  deploy_prefix = { for k, o in local.deployable : k => "${var.origins[o].origin_path == "" ? "" : "${trimprefix(var.origins[o].origin_path, "/")}/"}${trimprefix(local.behavior_prefix[k], "/")}" }

  # Logging

  logging_on        = var.logging.destination != "none"
  log_to_cloudwatch = var.logging.destination == "cloudwatch"
  log_to_s3         = var.logging.destination == "s3"

  # Delivery destinations accept log group names matching [\w-] only.
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html#send-logs-cloudwatch-logs
  log_group_name = "cloudfront-${var.name}"
  log_group_arn  = "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:log-group:${local.log_group_name}"

  delivery_source_name = "${var.name}-access"
  delivery_source_arn  = "arn:${local.partition}:logs:${local.global_region}:${local.account_id}:delivery-source:${local.delivery_source_name}"

  log_destination_arn = local.log_to_cloudwatch ? local.log_group_arn : (var.logging.prefix == "" ? var.logging.bucket_arn : "${var.logging.bucket_arn}/${var.logging.prefix}")

  # A destination's ARN cannot change while a delivery uses it, so a new
  # target gets a new destination (and delivery) by name.
  log_destination_name = "${var.name}-${var.logging.destination}-${substr(sha1("${local.log_destination_arn}|${var.logging.output_format}"), 0, 8)}"

  # Without a prefix CloudFront writes under AWSLogs/<account>/CloudFront/.
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html#bucket-path-examples
  log_object_resource = var.logging.prefix == "" ? "${var.logging.bucket_arn}/AWSLogs/${local.account_id}/*" : "${var.logging.bucket_arn}/${var.logging.prefix}/*"

  # Monitoring

  alarm_definitions = {
    "5xx-error-rate" = {
      metric     = "5xxErrorRate"
      threshold  = var.alarms.five_xx_rate_percent
      statistic  = "Average"
      percentile = null
      what       = "More than ${var.alarms.five_xx_rate_percent}% of viewer requests answered 5xx."
    }
    "4xx-error-rate" = {
      metric     = "4xxErrorRate"
      threshold  = var.alarms.four_xx_rate_percent
      statistic  = "Average"
      percentile = null
      what       = "More than ${var.alarms.four_xx_rate_percent}% of viewer requests answered 4xx: missing assets after a release, or a WAF block wave."
    }
    "origin-latency-p90" = {
      metric     = "OriginLatency"
      threshold  = var.alarms.origin_latency_p90_ms
      statistic  = null
      percentile = "p90"
      what       = "p90 origin first-byte latency above ${var.alarms.origin_latency_p90_ms} ms."
    }
  }

  alarms = var.alarms.enabled ? { for k, a in local.alarm_definitions : k => a if a.threshold > 0 } : {}

  # Key policy contract (v2)

  origin_keys = sort(distinct([for o in values(local.s3_origins) : o.kms_key_arn if o.kms_key_arn != ""]))

  kms_requirements = concat(
    # One entry per key, whichever origins share it.
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-s3.html#oac-permissions-sse-kms
    [for i, key in local.origin_keys : {
      key        = key
      sid        = length(local.origin_keys) == 1 ? "CloudFrontOriginRead" : "CloudFrontOriginRead${i + 1}"
      principals = { services = ["cloudfront.amazonaws.com"], arns = [], roles = [] }
      actions    = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"]
      conditions = [{ test = "StringEquals", variable = "AWS:SourceArn", values = [local.distribution_arn] }]
      purpose    = "CloudFront reads objects of origins ${join(", ", sort([for k, o in local.s3_origins : k if o.kms_key_arn == key]))} encrypted with this key, through origin access control. The distribution ARN is known after the first apply."
    }],
    local.log_to_cloudwatch && var.logging.kms_key_arn != "" ? [{
      key        = var.logging.kms_key_arn
      sid        = "CloudFrontAccessLogGroup"
      principals = { services = ["logs.${local.global_region}.amazonaws.com"], arns = [], roles = [] }
      actions    = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
      conditions = [{ test = "ArnEquals", variable = "kms:EncryptionContext:aws:logs:arn", values = [local.log_group_arn] }]
      purpose    = "CloudWatch Logs encrypts the access log group ${local.log_group_name}. Without it, creating the group fails."
    }] : [],
    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AWS-logs-infrastructure-V2-S3.html#AWS-logs-SSE-KMS-S3-V2
    local.log_to_s3 && var.logging.bucket_kms_key_arn != "" ? [{
      key        = var.logging.bucket_kms_key_arn
      sid        = "CloudFrontAccessLogDelivery"
      principals = { services = ["delivery.logs.amazonaws.com"], arns = [], roles = [] }
      actions    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
      conditions = [
        { test = "StringEquals", variable = "aws:SourceAccount", values = [local.account_id] },
        { test = "ArnLike", variable = "aws:SourceArn", values = [local.delivery_source_arn] },
      ]
      purpose = "Log delivery writes this distribution's access logs to the SSE-KMS bucket. Without it the logs arrive unreadable or not at all."
    }] : [],
  )
}
