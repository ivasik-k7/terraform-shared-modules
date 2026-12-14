# Only without artifacts.bucket_name. Synthetics' retention periods govern run records,
# not S3 objects (the deletion guide leaves them to you), so the lifecycle rule bounds the bucket.
resource "aws_s3_bucket" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket        = local.artifact_bucket
  force_destroy = var.artifacts.force_destroy

  tags = local.common_tags
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket                  = aws_s3_bucket.artifacts[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket = aws_s3_bucket.artifacts[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket = aws_s3_bucket.artifacts[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.artifacts.kms_key_arn != "" ? "aws:kms" : "AES256"
      kms_master_key_id = var.artifacts.kms_key_arn != "" ? var.artifacts.kms_key_arn : null
    }
    bucket_key_enabled = var.artifacts.kms_key_arn != ""
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket = aws_s3_bucket.artifacts[0].id

  rule {
    id     = "expire-artifacts"
    status = "Enabled"

    filter {}

    expiration {
      days = local.artifact_expiry
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_policy" "artifacts" {
  count = local.create_bucket ? 1 : 0

  bucket = aws_s3_bucket.artifacts[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.artifacts]
}
