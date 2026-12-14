# Standard logging v2 is vended log delivery, called in us-east-1 whatever the destination's Region.
# https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html#enable-access-logging-api

resource "aws_cloudwatch_log_group" "access" {
  count = local.create && local.log_to_cloudwatch ? 1 : 0

  region            = local.global_region
  name              = local.log_group_name
  retention_in_days = var.logging.retention_days
  kms_key_id        = var.logging.kms_key_arn != "" ? var.logging.kms_key_arn : null

  tags = local.common_tags
}

resource "aws_cloudwatch_log_delivery_source" "access" {
  count = local.create && local.logging_on ? 1 : 0

  region       = local.global_region
  name         = local.delivery_source_name
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.this[0].arn

  tags = local.common_tags
}

resource "aws_cloudwatch_log_delivery_destination" "access" {
  count = local.create && local.logging_on ? 1 : 0

  region        = local.global_region
  name          = local.log_destination_name
  output_format = var.logging.output_format

  delivery_destination_configuration {
    destination_resource_arn = local.log_destination_arn
  }

  tags = local.common_tags

  # The ARN is built so the name can hash it; the group must exist first.
  depends_on = [aws_cloudwatch_log_group.access]
}

resource "aws_cloudwatch_log_delivery" "access" {
  count = local.create && local.logging_on ? 1 : 0

  region                   = local.global_region
  delivery_source_name     = aws_cloudwatch_log_delivery_source.access[0].name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.access[0].arn
  record_fields            = length(var.logging.record_fields) > 0 ? var.logging.record_fields : null

  s3_delivery_configuration = local.log_to_s3 && var.logging.suffix_path != "" ? [{
    suffix_path                 = var.logging.suffix_path
    enable_hive_compatible_path = false
  }] : null

  tags = local.common_tags
}
