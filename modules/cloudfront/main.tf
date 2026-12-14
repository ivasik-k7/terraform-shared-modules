# One origin access control signs every S3 origin's requests; it names no bucket.
resource "aws_cloudfront_origin_access_control" "s3" {
  count = local.create && length(local.s3_origins) > 0 ? 1 : 0

  name        = "${var.name}-s3"
  description = "S3 origins of distribution ${var.name}"

  origin_access_control_origin_type = "s3"
  # always: every request is signed, and CloudFront reaches S3 over HTTPS only.
  # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-s3.html#oac-advanced-settings-s3
  signing_behavior = "always"
  signing_protocol = "sigv4"
}

resource "aws_cloudfront_distribution" "this" {
  count = local.create ? 1 : 0

  enabled             = var.enabled
  comment             = var.comment
  aliases             = var.aliases
  default_root_object = var.default_root_object
  http_version        = var.http_version
  is_ipv6_enabled     = var.ipv6_enabled
  price_class         = var.price_class
  web_acl_id          = var.web_acl_arn != "" ? var.web_acl_arn : null
  retain_on_delete    = var.retain_on_delete
  wait_for_deployment = var.wait_for_deployment

  dynamic "origin" {
    for_each = var.origins
    iterator = o

    content {
      origin_id                = o.key
      domain_name              = local.origin_domain[o.key]
      origin_path              = o.value.origin_path
      origin_access_control_id = o.value.type == "s3" ? one(aws_cloudfront_origin_access_control.s3[*].id) : null
      connection_attempts      = o.value.connection_attempts
      connection_timeout       = o.value.connection_timeout

      dynamic "custom_header" {
        for_each = contains(local.custom_header_origins, o.key) ? nonsensitive(toset(keys(var.origin_custom_headers[o.key]))) : toset([])

        content {
          name  = custom_header.value
          value = var.origin_custom_headers[o.key][custom_header.value]
        }
      }

      dynamic "custom_origin_config" {
        for_each = o.value.type == "custom" ? [o.value] : []

        content {
          origin_protocol_policy   = custom_origin_config.value.protocol_policy
          http_port                = custom_origin_config.value.http_port
          https_port               = custom_origin_config.value.https_port
          origin_ssl_protocols     = ["TLSv1.2"]
          origin_read_timeout      = custom_origin_config.value.read_timeout
          origin_keepalive_timeout = custom_origin_config.value.keepalive_timeout
        }
      }

      dynamic "vpc_origin_config" {
        for_each = o.value.type == "vpc" ? [o.value] : []

        content {
          vpc_origin_id            = vpc_origin_config.value.vpc_origin_id
          owner_account_id         = vpc_origin_config.value.vpc_origin_owner_account_id != "" ? vpc_origin_config.value.vpc_origin_owner_account_id : null
          origin_read_timeout      = vpc_origin_config.value.read_timeout
          origin_keepalive_timeout = vpc_origin_config.value.keepalive_timeout
        }
      }

      dynamic "origin_shield" {
        for_each = o.value.origin_shield_region != "" ? [o.value.origin_shield_region] : []

        content {
          enabled              = true
          origin_shield_region = origin_shield.value
        }
      }
    }
  }

  dynamic "origin_group" {
    for_each = var.origin_groups
    iterator = g

    content {
      origin_id = g.key

      failover_criteria {
        status_codes = g.value.status_codes
      }

      member {
        origin_id = g.value.primary
      }

      member {
        origin_id = g.value.secondary
      }
    }
  }

  default_cache_behavior {
    target_origin_id           = var.behaviors[local.default_key].target_origin
    allowed_methods            = var.behaviors[local.default_key].allowed_methods
    cached_methods             = var.behaviors[local.default_key].cached_methods
    cache_policy_id            = local.cache_policy_ids[local.default_key]
    origin_request_policy_id   = local.origin_request_policy_ids[local.default_key]
    response_headers_policy_id = local.response_headers_policy_ids[local.default_key]
    viewer_protocol_policy     = var.behaviors[local.default_key].viewer_protocol_policy
    compress                   = var.behaviors[local.default_key].compress

    dynamic "function_association" {
      for_each = local.function_associations[local.default_key]

      content {
        event_type   = function_association.key
        function_arn = function_association.value
      }
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = local.ordered_keys
    iterator = k

    content {
      path_pattern               = var.behaviors[k.value].path_pattern
      target_origin_id           = var.behaviors[k.value].target_origin
      allowed_methods            = var.behaviors[k.value].allowed_methods
      cached_methods             = var.behaviors[k.value].cached_methods
      cache_policy_id            = local.cache_policy_ids[k.value]
      origin_request_policy_id   = local.origin_request_policy_ids[k.value]
      response_headers_policy_id = local.response_headers_policy_ids[k.value]
      viewer_protocol_policy     = var.behaviors[k.value].viewer_protocol_policy
      compress                   = var.behaviors[k.value].compress

      dynamic "function_association" {
        for_each = local.function_associations[k.value]

        content {
          event_type   = function_association.key
          function_arn = function_association.value
        }
      }
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = var.geo_restriction.type
      locations        = var.geo_restriction.locations
    }
  }

  viewer_certificate {
    acm_certificate_arn            = var.certificate_arn != "" ? var.certificate_arn : null
    cloudfront_default_certificate = var.certificate_arn == ""
    # SNI: no dedicated IP addresses, and the only method that offers TLS 1.2+ policies.
    ssl_support_method = var.certificate_arn != "" ? "sni-only" : null
    # With the default certificate CloudFront sets TLSv1 itself.
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html#DownloadDistValues-security-policy
    minimum_protocol_version = var.certificate_arn != "" ? var.minimum_protocol_version : "TLSv1"
  }

  tags = local.common_tags

  lifecycle {
    precondition {
      condition     = alltrue([for b in values(var.behaviors) : contains(local.targets, b.target_origin)])
      error_message = "A behavior's target_origin is neither a key of origins nor of origin_groups: ${join(", ", [for k, b in var.behaviors : "${k} -> ${b.target_origin}" if !contains(local.targets, b.target_origin)])}."
    }

    precondition {
      condition     = alltrue([for g in values(var.origin_groups) : contains(keys(var.origins), g.primary) && contains(keys(var.origins), g.secondary)])
      error_message = "origin_groups members must be keys of origins (a group cannot contain a group)."
    }

    precondition {
      condition     = length(setintersection(keys(var.origins), keys(var.origin_groups))) == 0
      error_message = "origins and origin_groups share a key; a behavior could not say which one it targets."
    }

    precondition {
      condition     = nonsensitive(alltrue([for k in keys(var.origin_custom_headers) : contains(keys(var.origins), k)]))
      error_message = "origin_custom_headers has a key that is not an origin."
    }

    precondition {
      condition     = length(var.aliases) == 0 ? true : var.certificate_arn != ""
      error_message = "aliases need certificate_arn: CloudFront adds an alternate domain name only with a certificate that covers it."
    }

    precondition {
      # A wildcard covers exactly one label at its level.
      # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/CNAMEs.html#alternate-domain-names-requirements
      condition = length(var.certificate_domains) == 0 ? true : alltrue([for a in var.aliases : anytrue([
        for d in var.certificate_domains : d == a ? true : (
          startswith(d, "*.") ? (!startswith(a, "*.") && length(split(".", a)) == length(split(".", d)) && endswith(a, substr(d, 1, -1))) : false
        )
      ])])
      error_message = "The certificate does not cover these aliases: ${join(", ", [for a in var.aliases : a if !anytrue([for d in var.certificate_domains : d == a ? true : (startswith(d, "*.") ? (!startswith(a, "*.") && length(split(".", a)) == length(split(".", d)) && endswith(a, substr(d, 1, -1))) : false)])])}. CloudFront would refuse them at apply."
    }

    precondition {
      condition     = contains(local.used_header_presets, "security_cors") ? length(var.cors_allowed_origins) > 0 : true
      error_message = "A behavior uses the security_cors preset but cors_allowed_origins is empty: no origin would be allowed."
    }

    precondition {
      condition     = alltrue([for k in keys(var.release_versions) : contains(local.release_keys, k)])
      error_message = "release_versions seeds a key that no behavior's release_key reads: ${join(", ", [for k in keys(var.release_versions) : k if !contains(local.release_keys, k)])}."
    }
  }
}
