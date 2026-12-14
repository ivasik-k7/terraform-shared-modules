# The canary's Lambda function is cwsyn-<canary>-<id>, known once the canary exists; Lambda
# logs to /aws/lambda/<function>. Without this group the role cannot create one.
resource "aws_cloudwatch_log_group" "canary" {
  for_each = var.logs.managed ? local.canaries : {}

  region            = local.canary_regions[each.key]
  name              = "/aws/lambda/${split(":", aws_synthetics_canary.this[each.key].engine_arn)[6]}"
  retention_in_days = var.logs.retention_days
  kms_key_id        = lookup(var.logs.kms_key_arns, local.canary_regions[each.key], null)

  tags = merge(var.tags, each.value.tags, local.module_tags)

  lifecycle {
    precondition {
      # https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/encrypt-log-data-kms.html
      condition     = length(var.logs.kms_key_arns) == 0 ? true : contains(keys(var.logs.kms_key_arns), local.canary_regions[each.key])
      error_message = "logs.kms_key_arns has no key for ${local.canary_regions[each.key]}, where canary ${each.key} runs: its log group would not be encrypted with a key you control. CloudWatch Logs uses only a key in the group's Region; add one for ${local.canary_regions[each.key]}."
    }
  }
}
