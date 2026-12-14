# Cache and response headers presets. Each is created only when a behavior
# names it; a change updates the policy in place and the edge picks it up.

resource "aws_cloudfront_cache_policy" "preset" {
  for_each = local.create ? local.used_cache_presets : toset([])

  name        = "${var.name}-${replace(each.key, "_", "-")}"
  comment     = local.cache_presets[each.key].comment
  min_ttl     = local.cache_presets[each.key].min
  default_ttl = local.cache_presets[each.key].default
  max_ttl     = local.cache_presets[each.key].max

  # Nothing from the viewer varies the cache key: static assets are the same
  # for every viewer, and the compressed variants are keyed by encoding.
  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true

    cookies_config {
      cookie_behavior = "none"
    }

    headers_config {
      header_behavior = "none"
    }

    query_strings_config {
      query_string_behavior = "none"
    }
  }
}

resource "aws_cloudfront_response_headers_policy" "preset" {
  for_each = local.create ? local.used_header_presets : toset([])

  name    = "${var.name}-${replace(each.key, "_", "-")}"
  comment = each.key == "security_cors" ? "Security headers and CORS for ${join(" ", var.cors_allowed_origins)}" : "Security headers"

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = var.security_headers.hsts_max_age_seconds
      include_subdomains         = var.security_headers.hsts_include_subdomains
      preload                    = var.security_headers.hsts_preload
      override                   = true
    }

    content_type_options {
      override = true
    }

    frame_options {
      frame_option = var.security_headers.frame_options
      override     = true
    }

    referrer_policy {
      referrer_policy = var.security_headers.referrer_policy
      override        = true
    }

    dynamic "content_security_policy" {
      for_each = var.security_headers.content_security_policy != "" ? [var.security_headers.content_security_policy] : []

      content {
        content_security_policy = content_security_policy.value
        override                = true
      }
    }
  }

  dynamic "cors_config" {
    for_each = each.key == "security_cors" ? [var.cors_allowed_origins] : []

    content {
      access_control_allow_credentials = false
      access_control_max_age_sec       = 600
      origin_override                  = true

      access_control_allow_headers {
        items = ["Content-Type"]
      }

      access_control_allow_methods {
        items = ["GET", "HEAD", "OPTIONS"]
      }

      access_control_allow_origins {
        items = cors_config.value
      }
    }
  }
}
