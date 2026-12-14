# Built during the apply, so HCP Terraform's apply worker has the file; the path carries
# the canary name, Region and content hash, so any change that needs the zip rebuilds it.
resource "archive_file" "code" {
  for_each = local.packaged

  type             = "zip"
  output_path      = local.zip_paths[each.key]
  output_file_mode = "0644"

  source {
    content  = local.code[each.key]
    filename = "nodejs/node_modules/${local.code_file[each.key]}"
  }
}

resource "aws_synthetics_canary" "this" {
  for_each = local.canaries

  region             = local.canary_regions[each.key]
  name               = local.canary_names[each.key]
  execution_role_arn = aws_iam_role.canary[each.key].arn
  runtime_version    = local.runtimes[each.key]
  handler            = local.handlers[each.key]

  zip_file   = contains(keys(local.packaged), each.key) ? archive_file.code[each.key].output_path : null
  s3_bucket  = each.value.kind == "script" && each.value.script.s3_bucket != "" ? each.value.script.s3_bucket : null
  s3_key     = each.value.kind == "script" && each.value.script.s3_bucket != "" ? each.value.script.s3_key : null
  s3_version = each.value.kind == "script" && each.value.script.s3_version != "" ? each.value.script.s3_version : null

  artifact_s3_location     = "s3://${local.artifact_bucket}/${local.artifact_prefixes[each.key]}"
  success_retention_period = var.artifacts.success_retention_days
  failure_retention_period = var.artifacts.failure_retention_days

  artifact_config {
    s3_encryption {
      encryption_mode = var.artifacts.kms_key_arn != "" ? "SSE_KMS" : "SSE_S3"
      kms_key_arn     = var.artifacts.kms_key_arn != "" ? var.artifacts.kms_key_arn : null
    }
  }

  schedule {
    expression = each.value.schedule
    retry_config {
      max_retries = each.value.retries
    }
  }

  run_config {
    timeout_in_seconds    = each.value.timeout_seconds
    memory_in_mb          = each.value.memory_mb > 0 ? each.value.memory_mb : null
    active_tracing        = each.value.active_tracing
    environment_variables = length(each.value.environment) > 0 ? each.value.environment : null
  }

  dynamic "vpc_config" {
    for_each = local.in_vpc[each.key] ? [true] : []
    content {
      subnet_ids         = each.value.vpc_subnet_ids
      security_group_ids = each.value.vpc_security_group_ids
    }
  }

  start_canary = each.value.start
  # The Lambda function and layers go with the canary.
  delete_lambda = true

  tags = merge(var.tags, each.value.tags, local.module_tags)

  # The role's permissions must exist before the first run.
  depends_on = [
    aws_iam_role_policy.canary,
    aws_s3_bucket_policy.artifacts,
    aws_s3_bucket_server_side_encryption_configuration.artifacts,
  ]
}
