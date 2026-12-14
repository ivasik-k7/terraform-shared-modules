# The router: one viewer-request function for every behavior with spa_index or
# release_key, and the key value store that holds each release's version.

resource "aws_cloudfront_key_value_store" "this" {
  count = local.create && local.kvs_enabled ? 1 : 0

  name    = var.name
  comment = "Active release per micro-frontend for distribution ${var.name}. Written by CI."

  lifecycle {
    # Replaced only by a rename: the function moves to the new store before
    # the old one is deleted.
    create_before_destroy = true
  }
}

# Seeds only: CI owns every value after the first apply.
resource "aws_cloudfrontkeyvaluestore_key" "release" {
  for_each = local.create && local.kvs_enabled ? var.release_versions : {}

  key_value_store_arn = aws_cloudfront_key_value_store.this[0].arn
  key                 = each.key
  value               = each.value

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_cloudfront_function" "router" {
  count = local.create && local.router_enabled ? 1 : 0

  name    = "${var.name}-router"
  runtime = "cloudfront-js-2.0"
  comment = "SPA and release routing for distribution ${var.name}"
  code    = local.router_code
  publish = true

  key_value_store_associations = local.kvs_enabled ? [aws_cloudfront_key_value_store.this[0].arn] : []

  lifecycle {
    # A function associated with a behavior cannot be deleted, so a rename creates the new one first.
    # https://registry.terraform.io/providers/hashicorp/aws/6.57.1/docs/resources/cloudfront_function
    create_before_destroy = true

    precondition {
      # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-functions
      condition     = length(local.router_code) <= 10240
      error_message = "The generated router function is ${length(local.router_code)} bytes; CloudFront Functions allow 10 KB. Fewer routed behaviors, or shorter prefixes and entry point lists, bring it under."
    }
  }
}
