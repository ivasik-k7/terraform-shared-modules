# Every variable: description, type, nullable = false, a default unless it
# must be supplied, and a validation for anything that reaches an API.

variable "create" {
  description = "Create the resources. false plans nothing and leaves every output null."
  type        = bool
  default     = true
  nullable    = false
}

variable "name" {
  description = "Name of the distribution's own resources: the router function (<name>-router), the key value store (<name>), the cache and response headers policies (<name>-<preset>), the origin access control (<name>-s3), the access log group (cloudfront-<name>) and the log delivery. 1-40 letters, digits, - and _. Changing it replaces the function, the key value store, the log group and the log delivery; the distribution itself is updated in place."
  type        = string
  nullable    = false

  validation {
    # Function, key value store and log delivery names allow only these characters.
    condition     = can(regex("^[A-Za-z0-9_-]{1,40}$", var.name))
    error_message = "name must be 1-40 letters, digits, - and _."
  }
}

variable "comment" {
  description = "Distribution comment, shown in the console list. At most 128 characters."
  type        = string
  default     = ""
  nullable    = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html#DownloadDistValuesComment
    condition     = length(var.comment) <= 128
    error_message = "comment must be at most 128 characters."
  }
}

variable "tags" {
  description = "Tags for every resource that takes them (the key value store and origin access control take none). The module adds ManagedBy and Module last, so they cannot be overridden."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "enabled" {
  description = "Serve requests. false keeps the distribution and its configuration but answers no viewer: use it to take a site offline without losing the domain name."
  type        = bool
  default     = true
  nullable    = false
}

# Origins

variable "origins" {
  description = <<-EOT
    Origins, keyed by a static name of your choosing (it is the origin ID that behaviors target).
    - type: s3 (a bucket behind origin access control the module creates, requests always signed with SigV4), custom (an ALB, API Gateway, another HTTPS site) or vpc (a CloudFront VPC origin created elsewhere).
    - bucket_name, bucket_region (s3): the bucket. The origin uses the bucket's regional endpoint, built from the name, so the bucket policy can take this distribution's ARN without a cycle. bucket_region empty: the provider's Region.
    - kms_key_arn (s3): the key the objects are encrypted with (SSE-KMS). Adds an entry to kms_key_policy_requirements and the key to deployment_policy.
    - origin_path: a folder in the origin that every request is prefixed with, such as /shell. Starts with /, does not end with /.
    - domain_name (custom, vpc): the origin's host name.
    - protocol_policy (custom): https-only (default), http-only or match-viewer. CloudFront speaks TLS 1.2 to the origin; older protocols are not offered.
    - http_port, https_port, read_timeout (1-120 s, default 30), keepalive_timeout (1-300 s, default 5) (custom, vpc).
    - connection_attempts (1-3), connection_timeout (1-10 s).
    - vpc_origin_id, vpc_origin_owner_account_id (vpc): the VPC origin, and its owner when it is shared from another account.
    - origin_shield_region: turn on Origin Shield in this Region (pick the one nearest the origin). Billed per request that reaches Origin Shield, $0.0075-0.016 per 10,000 by edge region (COSTS.md); empty: off.
    Secret headers for custom origins go in origin_custom_headers, not here.
  EOT
  type = map(object({
    type                        = string
    bucket_name                 = optional(string, "")
    bucket_region               = optional(string, "")
    kms_key_arn                 = optional(string, "")
    origin_path                 = optional(string, "")
    domain_name                 = optional(string, "")
    protocol_policy             = optional(string, "https-only")
    http_port                   = optional(number, 80)
    https_port                  = optional(number, 443)
    read_timeout                = optional(number, 30)
    keepalive_timeout           = optional(number, 5)
    connection_attempts         = optional(number, 3)
    connection_timeout          = optional(number, 10)
    vpc_origin_id               = optional(string, "")
    vpc_origin_owner_account_id = optional(string, "")
    origin_shield_region        = optional(string, "")
  }))
  nullable = false

  validation {
    condition     = length(var.origins) >= 1 && length(var.origins) <= 100
    error_message = "origins needs at least one origin and at most 100 (CloudFront's default quota per distribution)."
  }

  validation {
    condition     = alltrue([for k in keys(var.origins) : can(regex("^[A-Za-z0-9_-]{1,64}$", k))])
    error_message = "origins keys must be 1-64 letters, digits, - and _."
  }

  validation {
    condition     = alltrue([for o in values(var.origins) : contains(["s3", "custom", "vpc"], o.type)])
    error_message = "origins[*].type must be s3, custom or vpc."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucketnamingrules.html
    condition = alltrue([for o in values(var.origins) : o.type == "s3" ? (
      can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", o.bucket_name)) && o.domain_name == ""
    ) : o.bucket_name == "" && o.bucket_region == "" && o.kms_key_arn == ""])
    error_message = "An s3 origin needs bucket_name (a valid bucket name) and no domain_name; bucket_name, bucket_region and kms_key_arn are for s3 origins only."
  }

  validation {
    condition = alltrue([for o in values(var.origins) : o.type == "s3" ? true : (
      length(o.domain_name) <= 253 && can(regex("^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,63}$", o.domain_name))
    )])
    error_message = "A custom or vpc origin needs domain_name: a host name such as api.example.com, without scheme, port or path."
  }

  validation {
    condition = alltrue([for o in values(var.origins) : o.type == "vpc" ? can(regex("^vo_[A-Za-z0-9]+$", o.vpc_origin_id)) : (
      o.vpc_origin_id == "" && o.vpc_origin_owner_account_id == ""
    )])
    error_message = "A vpc origin needs vpc_origin_id (vo_...); vpc_origin_id and vpc_origin_owner_account_id are for vpc origins only."
  }

  validation {
    condition     = alltrue([for o in values(var.origins) : o.vpc_origin_owner_account_id == "" ? true : can(regex("^[0-9]{12}$", o.vpc_origin_owner_account_id))])
    error_message = "vpc_origin_owner_account_id must be empty or a 12-digit account ID."
  }

  validation {
    condition     = alltrue([for o in values(var.origins) : contains(["https-only", "http-only", "match-viewer"], o.protocol_policy)])
    error_message = "protocol_policy must be https-only, http-only or match-viewer."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesOrigin.html#DownloadDistValuesOriginPath
    condition     = alltrue([for o in values(var.origins) : o.origin_path == "" ? true : can(regex("^(/[A-Za-z0-9._~!$&'()*+,;=:@%-]+)+$", o.origin_path))])
    error_message = "origin_path must be empty or a path that starts with / and does not end with /, such as /shell."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-web-distributions
    condition = alltrue([for o in values(var.origins) : alltrue([
      o.read_timeout >= 1, o.read_timeout <= 120,
      o.keepalive_timeout >= 1, o.keepalive_timeout <= 300,
      o.connection_attempts >= 1, o.connection_attempts <= 3,
      o.connection_timeout >= 1, o.connection_timeout <= 10,
      o.http_port >= 1, o.http_port <= 65535, o.https_port >= 1, o.https_port <= 65535,
    ])])
    error_message = "Origin timeouts and ports out of range: read_timeout 1-120, keepalive_timeout 1-300, connection_attempts 1-3, connection_timeout 1-10, ports 1-65535."
  }

  validation {
    condition = alltrue([for o in values(var.origins) : alltrue([
      for r in [o.bucket_region, o.origin_shield_region] : r == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", r))
    ])])
    error_message = "bucket_region and origin_shield_region must be empty or a Region name such as eu-west-2."
  }

  validation {
    condition = alltrue([for o in values(var.origins) : o.kms_key_arn == "" ? true : (
      can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[A-Za-z0-9-]+$", o.kms_key_arn))
    )])
    error_message = "kms_key_arn must be empty or a KMS key ARN (not an alias)."
  }
}

variable "origin_custom_headers" {
  description = "Headers CloudFront adds to every request to an origin, keyed by origin key and then header name: typically the shared secret an ALB rule or API checks so that only this distribution can reach it. Sensitive, so the values stay out of plan output; they are still stored in state in plain text. Rotate by accepting the new value at the origin first."
  type        = map(map(string))
  default     = {}
  nullable    = false
  sensitive   = true

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-custom-headers
    condition = nonsensitive(alltrue([for headers in values(var.origin_custom_headers) : length(headers) <= 30 ? alltrue([
      for name, value in headers : can(regex("^[A-Za-z0-9-]{1,256}$", name)) && length(value) >= 1 && length(value) <= 1783
    ]) : false]))
    error_message = "origin_custom_headers: at most 30 headers per origin; names of 1-256 letters, digits and -; values of 1-1783 characters."
  }
}

variable "origin_groups" {
  description = "Failover pairs, keyed by a static name that behaviors can target like an origin. CloudFront sends each request to primary and retries on secondary when primary answers one of status_codes (default 500, 502, 503, 504) or cannot be reached. Both members must be keys of origins."
  type = map(object({
    primary      = string
    secondary    = string
    status_codes = optional(list(number), [500, 502, 503, 504])
  }))
  default  = {}
  nullable = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-web-distributions
    condition     = length(var.origin_groups) <= 10
    error_message = "At most 10 origin groups per distribution (CloudFront's default quota)."
  }

  validation {
    condition     = alltrue([for k in keys(var.origin_groups) : can(regex("^[A-Za-z0-9_-]{1,64}$", k))])
    error_message = "origin_groups keys must be 1-64 letters, digits, - and _."
  }

  validation {
    condition = alltrue([for g in values(var.origin_groups) : g.primary != g.secondary && length(g.status_codes) >= 1 && alltrue([
      for c in g.status_codes : c >= 400 && c <= 599
    ])])
    error_message = "An origin group needs two different members and at least one 4xx or 5xx status code."
  }
}

# Behaviors

variable "behaviors" {
  description = <<-EOT
    Cache behaviors, keyed by a static name (for a micro-frontend, its name: deployment_policy is keyed the same way). Exactly one has path_pattern = "*": the default behavior, usually the shell application. The others are evaluated by ascending order, first match wins.
    - path_pattern, order: the pattern (/catalog/*) and its precedence. Unique.
    - target_origin: a key of origins or origin_groups.
    - cache_policy: a module preset - origin_controlled (default: follow each object's Cache-Control, cache nothing that has none), immutable (hashed assets: one year unless the object says otherwise), entry_point (index.html, remoteEntry.js, mf-manifest.json: at most 60 s at the edge) - or an AWS managed policy by name (CachingOptimized, CachingDisabled, UseOriginCacheControlHeaders, ...), or a policy ID.
    - origin_request_policy: empty (S3 needs none), an AWS managed policy by name (AllViewerExceptHostHeader for API Gateway and Lambda URLs, CORS-S3Origin, ...), or an ID.
    - response_headers_policy: security (default: HSTS, nosniff, frame options, referrer policy, CSP from security_headers), security_cors (the same plus CORS for cors_allowed_origins: for a remote entry loaded by a shell on another origin), an AWS managed policy by name, an ID, or empty for none.
    - allowed_methods: GET+HEAD (default), GET+HEAD+OPTIONS, or all seven. cached_methods: GET+HEAD, or GET+HEAD+OPTIONS.
    - viewer_protocol_policy: redirect-to-https (default), https-only or allow-all. compress: gzip and Brotli at the edge (default true).
    - function_associations: event type (viewer-request, viewer-response) => CloudFront function ARN of your own. A behavior that uses the router cannot take a viewer-request function of its own.
    - spa_index: client-side routing. An extensionless path under the behavior's prefix (/catalog/orders/42) is served the prefix's index (/catalog/index.html); a missing asset (/catalog/app.js) is not, so it still fails as 403/404 instead of returning HTML. Empty: off. Default: off.
    - release_key, entry_points: release routing. The key value store key that holds this micro-frontend's active version; the router serves the index and each listed entry point (remoteEntry.js, mf-manifest.json, relative to the prefix) from <prefix><version>/. Build with publicPath <prefix><version>/ so chunks are already versioned. CI changes the version with one key update; no distribution deployment, no invalidation.
    spa_index and release_key need a path_pattern of the form /a/b/* (or "*"), because the router works on that prefix.
  EOT
  type = map(object({
    path_pattern            = string
    order                   = optional(number, 0)
    target_origin           = string
    cache_policy            = optional(string, "origin_controlled")
    origin_request_policy   = optional(string, "")
    response_headers_policy = optional(string, "security")
    allowed_methods         = optional(list(string), ["GET", "HEAD"])
    cached_methods          = optional(list(string), ["GET", "HEAD"])
    viewer_protocol_policy  = optional(string, "redirect-to-https")
    compress                = optional(bool, true)
    function_associations   = optional(map(string), {})
    spa_index               = optional(string, "")
    release_key             = optional(string, "")
    entry_points            = optional(list(string), [])
  }))
  nullable = false

  validation {
    condition     = length([for b in values(var.behaviors) : b if b.path_pattern == "*"]) == 1
    error_message = "behaviors needs exactly one entry with path_pattern = \"*\": the default behavior."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-web-distributions
    condition     = length(var.behaviors) <= 75
    error_message = "At most 75 behaviors per distribution (CloudFront's default quota, the default behavior included)."
  }

  validation {
    condition     = alltrue([for k in keys(var.behaviors) : can(regex("^[A-Za-z0-9_-]{1,40}$", k))])
    error_message = "behaviors keys must be 1-40 letters, digits, - and _."
  }

  validation {
    # CloudFront treats a leading / as implied, so /a/* and a/* are the same pattern.
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesCacheBehavior.html#DownloadDistValuesPathPattern
    condition     = alltrue([for b in values(var.behaviors) : can(regex("^[A-Za-z0-9_.*$/~\"'@:+&?-]{1,255}$", b.path_pattern))])
    error_message = "path_pattern must be 1-255 of letters, digits and _ - . * $ / ~ \" ' @ : + & ?."
  }

  validation {
    condition     = length(distinct([for b in values(var.behaviors) : trimprefix(b.path_pattern, "/")])) == length(var.behaviors)
    error_message = "Two behaviors have the same path_pattern (a leading / does not make a pattern different). Only the first would ever match."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : b.path_pattern == "*" ? true : (b.order >= 0 && b.order <= 9999 && floor(b.order) == b.order)])
    error_message = "order must be a whole number from 0 to 9999."
  }

  validation {
    condition     = length(distinct([for b in values(var.behaviors) : b.order if b.path_pattern != "*"])) == length([for b in values(var.behaviors) : b if b.path_pattern != "*"])
    error_message = "Two behaviors have the same order: precedence would depend on key names. Give each a unique order."
  }

  validation {
    condition = alltrue([for b in values(var.behaviors) : contains([
      jsonencode(["GET", "HEAD"]),
      jsonencode(["GET", "HEAD", "OPTIONS"]),
      jsonencode(["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]),
    ], jsonencode(sort(distinct(b.allowed_methods))))])
    error_message = "allowed_methods must be [GET, HEAD], [GET, HEAD, OPTIONS], or all seven of DELETE, GET, HEAD, OPTIONS, PATCH, POST, PUT: the three sets CloudFront accepts."
  }

  validation {
    condition = alltrue([for b in values(var.behaviors) : jsonencode(sort(distinct(b.cached_methods))) == jsonencode(["GET", "HEAD"]) ? true : (
      jsonencode(sort(distinct(b.cached_methods))) == jsonencode(["GET", "HEAD", "OPTIONS"]) && contains(b.allowed_methods, "OPTIONS")
    )])
    error_message = "cached_methods must be [GET, HEAD], or [GET, HEAD, OPTIONS] when OPTIONS is allowed."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : contains(["redirect-to-https", "https-only", "allow-all"], b.viewer_protocol_policy)])
    error_message = "viewer_protocol_policy must be redirect-to-https, https-only or allow-all."
  }

  validation {
    condition = alltrue([for b in values(var.behaviors) : alltrue([
      for event, arn in b.function_associations : contains(["viewer-request", "viewer-response"], event) && can(regex("^arn:aws[a-z-]*:cloudfront::[0-9]{12}:function/[A-Za-z0-9_-]{1,64}$", arn))
    ])])
    error_message = "function_associations maps viewer-request or viewer-response to a CloudFront function ARN (arn:aws:cloudfront::<account>:function/<name>). Lambda@Edge is not offered."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : contains(concat(keys(local.cache_presets), keys(local.managed_cache_policies)), b.cache_policy) ? true : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", b.cache_policy))])
    error_message = "cache_policy must be a module preset (immutable, entry_point, origin_controlled), an AWS managed cache policy name, or a cache policy ID."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : b.origin_request_policy == "" ? true : (contains(keys(local.managed_origin_request_policies), b.origin_request_policy) ? true : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", b.origin_request_policy)))])
    error_message = "origin_request_policy must be empty, an AWS managed origin request policy name, or a policy ID."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : b.response_headers_policy == "" ? true : (contains(concat(local.header_presets, keys(local.managed_response_headers_policies)), b.response_headers_policy) ? true : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", b.response_headers_policy)))])
    error_message = "response_headers_policy must be empty, a module preset (security, security_cors), an AWS managed response headers policy name, or a policy ID."
  }

  validation {
    condition = alltrue([for b in values(var.behaviors) : (b.spa_index == "" && b.release_key == "") ? true : (
      b.path_pattern == "*" ? true : can(regex("^/?([A-Za-z0-9._~-]+/)+\\*$", b.path_pattern))
    )])
    error_message = "spa_index and release_key need a path_pattern of the form /prefix/* (or \"*\"): the router rewrites paths under that prefix."
  }

  validation {
    condition = alltrue([for b in values(var.behaviors) : alltrue([
      for f in concat(b.spa_index == "" ? [] : [b.spa_index], b.entry_points) : can(regex("^[A-Za-z0-9._~-]+(/[A-Za-z0-9._~-]+)*$", f)) && strcontains(f, ".")
    ])])
    error_message = "spa_index and entry_points are file paths relative to the behavior's prefix, with an extension and without a leading /, such as index.html or remoteEntry.js."
  }

  validation {
    # KVS keys are at most 512 bytes; the router keeps them to a safe charset.
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-keyvaluestores
    condition     = alltrue([for b in values(var.behaviors) : b.release_key == "" ? true : can(regex("^[A-Za-z0-9._-]{1,128}$", b.release_key))])
    error_message = "release_key must be empty or 1-128 letters, digits, . _ and -."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : length(b.entry_points) == 0 ? true : b.release_key != ""])
    error_message = "entry_points are served through release routing and need a release_key."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : b.release_key == "" ? true : (b.spa_index != "" || length(b.entry_points) > 0)])
    error_message = "release_key needs spa_index or entry_points: the router serves only those from the release's version, so a key alone routes nothing."
  }

  validation {
    condition     = alltrue([for b in values(var.behaviors) : (b.spa_index == "" && b.release_key == "") ? true : !contains(keys(b.function_associations), "viewer-request")])
    error_message = "A behavior that uses the router (spa_index or release_key) cannot have its own viewer-request function: CloudFront allows one function per event type."
  }
}

variable "release_versions" {
  description = "Initial value of release keys, release_key => version (v42, 2026-12-14.3). Terraform creates each key once and then ignores its value: CI owns it, so a release never shows as drift and an apply never rolls one back. A key missing from the store makes the router serve the unversioned path, so seed every key or let CI write it before the first request."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for v in values(var.release_versions) : can(regex("^[A-Za-z0-9._-]{1,64}$", v)) && v != "." && v != ".."])
    error_message = "release_versions values must be 1-64 letters, digits, . _ and - (and not . or ..): the router ignores anything else."
  }
}

# Response headers

variable "security_headers" {
  description = <<-EOT
    The security and security_cors response headers presets. CloudFront overrides whatever the origin sends for these headers.
    - hsts_max_age_seconds (default 63072000, two years), hsts_include_subdomains (default true), hsts_preload (default false: preload lists are hard to leave; turn it on only for a domain whose every subdomain is HTTPS for good).
    - frame_options: DENY (default) or SAMEORIGIN. For finer control set frame-ancestors in the CSP.
    - referrer_policy: default strict-origin-when-cross-origin.
    - content_security_policy: the CSP header value; empty sends none. At most 1783 characters.
  EOT
  type = object({
    hsts_max_age_seconds    = optional(number, 63072000)
    hsts_include_subdomains = optional(bool, true)
    hsts_preload            = optional(bool, false)
    frame_options           = optional(string, "DENY")
    referrer_policy         = optional(string, "strict-origin-when-cross-origin")
    content_security_policy = optional(string, "")
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["DENY", "SAMEORIGIN"], var.security_headers.frame_options)
    error_message = "security_headers.frame_options must be DENY or SAMEORIGIN."
  }

  validation {
    condition     = contains(["no-referrer", "no-referrer-when-downgrade", "origin", "origin-when-cross-origin", "same-origin", "strict-origin", "strict-origin-when-cross-origin", "unsafe-url"], var.security_headers.referrer_policy)
    error_message = "security_headers.referrer_policy must be a Referrer-Policy value CloudFront accepts, such as strict-origin-when-cross-origin."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html#limits-custom-headers
    condition     = length(var.security_headers.content_security_policy) <= 1783
    error_message = "security_headers.content_security_policy is longer than the 1783 characters CloudFront allows by default."
  }

  validation {
    condition     = var.security_headers.hsts_max_age_seconds >= 0 && floor(var.security_headers.hsts_max_age_seconds) == var.security_headers.hsts_max_age_seconds
    error_message = "security_headers.hsts_max_age_seconds must be a whole number of seconds, 0 or more."
  }
}

variable "cors_allowed_origins" {
  description = "Origins allowed to load this distribution's resources cross-origin, for the security_cors preset: the shell's origin, such as https://www.example.com. The preset allows GET, HEAD and OPTIONS with the Content-Type request header, no credentials, and lets browsers cache the preflight for 600 s."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for o in var.cors_allowed_origins : can(regex("^(https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?|http://localhost(:[0-9]{1,5})?)$", o))])
    error_message = "cors_allowed_origins entries must be https://host[:port] in lowercase (or http://localhost[:port] for development), without a path or trailing /. \"*\" is not offered."
  }
}

# Viewers: domains, TLS, edge locations

variable "aliases" {
  description = "Alternate domain names (CNAMEs), lowercase, such as www.example.com or *.example.com. Each needs certificate_arn covering it, and DNS records pointing at the distribution: output.alias_records."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/CNAMEs.html#alternate-domain-names-requirements
    condition     = alltrue([for a in var.aliases : length(a) <= 253 && can(regex("^(\\*\\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$", a))])
    error_message = "aliases must be lowercase domain names, with * only as the whole leftmost label (*.example.com)."
  }

  validation {
    condition     = length(distinct(var.aliases)) == length(var.aliases) && length(var.aliases) <= 100
    error_message = "aliases must be distinct, at most 100 (CloudFront's default quota)."
  }
}

variable "certificate_arn" {
  description = "ACM certificate for the aliases, which CloudFront requires in us-east-1. Served with SNI (no dedicated IP charge). Empty: the *.cloudfront.net certificate, which allows no aliases and makes CloudFront use the TLSv1 security policy."
  type        = string
  default     = ""
  nullable    = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html#https-requirements-aws-region
    condition     = var.certificate_arn == "" ? true : can(regex("^arn:aws[a-z-]*:acm:us-east-1:[0-9]{12}:certificate/[A-Za-z0-9-]+$", var.certificate_arn))
    error_message = "certificate_arn must be an ACM certificate ARN in us-east-1 (arn:aws:acm:us-east-1:...): CloudFront uses certificates from no other Region."
  }
}

variable "certificate_domains" {
  description = "Every name on the certificate (modules/acm: certificates[<key>].subject_alternative_names, which lists the subject first). When set, the plan refuses an alias the certificate does not cover, instead of the API refusing it at apply. A wildcard covers exactly one level: *.example.com covers www.example.com, not example.com or a.b.example.com."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "minimum_protocol_version" {
  description = "Viewer security policy with a custom certificate: TLSv1.2_2021 (default), TLSv1.2_2019, TLSv1.2_2025 (fewer ciphers) or TLSv1.3_2025 (TLS 1.3 only: older clients cannot connect). Policies below TLS 1.2 are not offered."
  type        = string
  default     = "TLSv1.2_2021"
  nullable    = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/secure-connections-supported-viewer-protocols-ciphers.html
    condition     = contains(["TLSv1.2_2019", "TLSv1.2_2021", "TLSv1.2_2025", "TLSv1.3_2025"], var.minimum_protocol_version)
    error_message = "minimum_protocol_version must be TLSv1.2_2019, TLSv1.2_2021, TLSv1.2_2025 or TLSv1.3_2025."
  }
}

variable "http_version" {
  description = "Highest HTTP version offered to viewers: http2and3 (default), http2, http3 or http1.1. HTTP/3 needs TLS 1.3 and SNI on the client."
  type        = string
  default     = "http2and3"
  nullable    = false

  validation {
    condition     = contains(["http1.1", "http2", "http3", "http2and3"], var.http_version)
    error_message = "http_version must be http1.1, http2, http3 or http2and3."
  }
}

variable "ipv6_enabled" {
  description = "Answer viewers over IPv6 too. alias_records then carries an AAAA record per alias besides the A record."
  type        = bool
  default     = true
  nullable    = false
}

variable "price_class" {
  description = "Which edge locations serve viewers: PriceClass_100 (default, the least expensive set), PriceClass_200 or PriceClass_All. Outside its class a viewer is served from the lowest-latency location in the class, more slowly. Data transfer out costs $0.085 per GB (first 10 TB a month) from United States, Canada and Europe edges and $0.109-0.120 per GB from Asia Pacific, India, Japan, Middle East, South Africa, South America and Australia edges; which countries each class includes is on the CloudFront pricing page. COSTS.md has the table."
  type        = string
  default     = "PriceClass_100"
  nullable    = false

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "geo_restriction" {
  description = "Country restriction: type none (default), whitelist (serve only these countries) or blacklist (serve all but these), with ISO 3166-1 alpha-2 codes. Viewers that are refused get 403."
  type = object({
    type      = optional(string, "none")
    locations = optional(list(string), [])
  })
  default  = {}
  nullable = false

  validation {
    condition = contains(["none", "whitelist", "blacklist"], var.geo_restriction.type) ? (
      var.geo_restriction.type == "none" ? length(var.geo_restriction.locations) == 0 : length(var.geo_restriction.locations) > 0
    ) : false
    error_message = "geo_restriction.type must be none (with no locations), whitelist or blacklist (with at least one location)."
  }

  validation {
    condition     = alltrue([for c in var.geo_restriction.locations : can(regex("^[A-Z]{2}$", c))])
    error_message = "geo_restriction.locations must be ISO 3166-1 alpha-2 country codes in upper case, such as GB."
  }
}

variable "web_acl_arn" {
  description = "AWS WAF web ACL with CLOUDFRONT scope (modules/wafv2: web_acl_arn). Its ARN is arn:aws:wafv2:us-east-1:<account>:global/webacl/<name>/<id>. Empty: no WAF, which advisory check web_acl_is_attached reports."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.web_acl_arn == "" ? true : can(regex("^arn:aws[a-z-]*:wafv2:us-east-1:[0-9]{12}:global/webacl/[A-Za-z0-9_-]{1,128}/[A-Za-z0-9-]{1,128}$", var.web_acl_arn))
    error_message = "web_acl_arn must be a WAFv2 web ACL with CLOUDFRONT scope: arn:aws:wafv2:us-east-1:<account>:global/webacl/<name>/<id>. A REGIONAL web ACL cannot be attached to CloudFront."
  }
}

variable "default_root_object" {
  description = "Object served for a request to / (index.html). Only the root: deeper paths are routed by spa_index."
  type        = string
  default     = "index.html"
  nullable    = false

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html#DownloadDistValuesDefaultRootObject
    condition     = var.default_root_object == "" ? true : can(regex("^[A-Za-z0-9_.*$~\"'-][A-Za-z0-9_.*$/~\"'-]{0,254}$", var.default_root_object))
    error_message = "default_root_object must be empty or an object name of up to 255 characters, without a leading /."
  }
}

# Lifecycle

variable "retain_on_delete" {
  description = "On destroy, disable the distribution instead of deleting it. It then has to be deleted by hand, but its domain name and configuration survive a mistaken destroy."
  type        = bool
  default     = false
  nullable    = false
}

variable "wait_for_deployment" {
  description = "Wait until every change has reached the edge (typically minutes) before the apply finishes, so anything that runs after the apply sees the new configuration."
  type        = bool
  default     = true
  nullable    = false
}

# Logging and monitoring

variable "logging" {
  description = <<-EOT
    Standard access logs (v2), delivered by CloudWatch Logs vended log delivery from us-east-1.
    - destination: cloudwatch (default: a log group the module creates in us-east-1, cloudfront-<name>), s3 (a bucket you own) or none.
    - retention_days (cloudwatch): default 30. Ingestion is $0.50 per GB (first 10 TB a month) and storage $0.03 per GB-month, in us-east-1; 0 keeps logs forever, the line that grows without bound.
    - kms_key_arn (cloudwatch): a us-east-1 key for the log group; see kms_key_policy_requirements.
    - bucket_arn, prefix, suffix_path, bucket_kms_key_arn (s3): the bucket (arn:aws:s3:::name; the name may not contain dots), a key prefix (empty: AWSLogs/<account>/CloudFront/), a partition path such as {DistributionId}/{yyyy}/{MM}/{dd}/{HH}, and the bucket's SSE-KMS key. CloudFront charges nothing to deliver to S3; S3 storage is the bucket owner's, and its lifecycle bounds it. The bucket policy statement is in log_bucket_policy_requirements.
    - output_format: json (default), plain, w3c, raw, or parquet (s3 only, $0.03 per GB converted). Changing it replaces the delivery destination.
    - record_fields: the fields to log; empty logs the default set.
  EOT
  type = object({
    destination        = optional(string, "cloudwatch")
    retention_days     = optional(number, 30)
    kms_key_arn        = optional(string, "")
    bucket_arn         = optional(string, "")
    prefix             = optional(string, "")
    suffix_path        = optional(string, "")
    bucket_kms_key_arn = optional(string, "")
    output_format      = optional(string, "json")
    record_fields      = optional(list(string), [])
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["cloudwatch", "s3", "none"], var.logging.destination)
    error_message = "logging.destination must be cloudwatch, s3 or none."
  }

  validation {
    condition     = contains([0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.logging.retention_days)
    error_message = "logging.retention_days must be 0 or a retention period CloudWatch Logs accepts."
  }

  validation {
    condition     = var.logging.kms_key_arn == "" ? true : can(regex("^arn:aws[a-z-]*:kms:us-east-1:[0-9]{12}:key/[A-Za-z0-9-]+$", var.logging.kms_key_arn))
    error_message = "logging.kms_key_arn must be empty or a KMS key ARN in us-east-1, where the log group is."
  }

  validation {
    # Delivery destinations accept bucket names matching [\w-] only.
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html#prefix-s3-buckets
    condition = var.logging.destination == "s3" ? can(regex("^arn:aws[a-z-]*:s3:::[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.logging.bucket_arn)) : (
      var.logging.bucket_arn == "" && var.logging.prefix == "" && var.logging.suffix_path == "" && var.logging.bucket_kms_key_arn == ""
    )
    error_message = "logging.destination = s3 needs bucket_arn (arn:aws:s3:::name, a name without dots); bucket_arn, prefix, suffix_path and bucket_kms_key_arn are for s3 only."
  }

  validation {
    condition     = can(regex("^([A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*)?$", var.logging.prefix)) && can(regex("^[A-Za-z0-9_{}/-]*$", var.logging.suffix_path))
    error_message = "logging.prefix must be path segments of letters, digits, _ and - without leading or trailing /; suffix_path may also use the {DistributionId} {yyyy} {MM} {dd} {HH} {accountid} variables."
  }

  validation {
    condition     = var.logging.bucket_kms_key_arn == "" ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[A-Za-z0-9-]+$", var.logging.bucket_kms_key_arn))
    error_message = "logging.bucket_kms_key_arn must be empty or a KMS key ARN."
  }

  validation {
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html#supported-log-file-format
    condition     = contains(["json", "plain", "w3c", "raw", "parquet"], var.logging.output_format) && (var.logging.output_format == "parquet" ? var.logging.destination == "s3" : true)
    error_message = "logging.output_format must be json, plain, w3c, raw, or parquet with destination s3."
  }
}

variable "additional_metrics" {
  description = "Turn on CloudFront's additional distribution metrics: cache hit rate, origin latency and error rates per status code, at 1-minute granularity. Up to 8 metrics at $0.30 per metric-month in us-east-1, so at most $2.40 a month. Needed for alarms.origin_latency_p90_ms."
  type        = bool
  default     = false
  nullable    = false
}

variable "alarms" {
  description = <<-EOT
    CloudWatch alarms on the distribution, created in us-east-1 where CloudFront publishes its metrics ($0.10 per alarm-month).
    - enabled: create them (default false).
    - actions: SNS topic ARNs to notify on alarm and on recovery. The alarms are in us-east-1; README "Limits" covers topics in other Regions.
    - five_xx_rate_percent: 5xxErrorRate threshold (default 1). 0 turns the alarm off.
    - four_xx_rate_percent: 4xxErrorRate threshold (default 10): with spa_index a missing asset is a 4xx, not a 200, so this catches a broken release. 0 turns it off.
    - origin_latency_p90_ms: p90 OriginLatency threshold; needs additional_metrics. 0 (default) turns it off.
    - period_seconds (default 60), evaluation_periods (default 5), datapoints_to_alarm (default 3).
  EOT
  type = object({
    enabled               = optional(bool, false)
    actions               = optional(list(string), [])
    five_xx_rate_percent  = optional(number, 1)
    four_xx_rate_percent  = optional(number, 10)
    origin_latency_p90_ms = optional(number, 0)
    period_seconds        = optional(number, 60)
    evaluation_periods    = optional(number, 5)
    datapoints_to_alarm   = optional(number, 3)
  })
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for a in var.alarms.actions : can(regex("^arn:aws[a-z-]*:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]{1,256}(\\.fifo)?$", a))])
    error_message = "alarms.actions must be SNS topic ARNs."
  }

  validation {
    condition = alltrue([
      var.alarms.five_xx_rate_percent >= 0, var.alarms.five_xx_rate_percent <= 100,
      var.alarms.four_xx_rate_percent >= 0, var.alarms.four_xx_rate_percent <= 100,
      var.alarms.origin_latency_p90_ms >= 0,
      contains([60, 300, 900, 3600], var.alarms.period_seconds),
      var.alarms.evaluation_periods >= 1,
      var.alarms.datapoints_to_alarm >= 1, var.alarms.datapoints_to_alarm <= var.alarms.evaluation_periods,
    ])
    error_message = "alarms: rates are percentages 0-100, latency 0 or more, period_seconds 60, 300, 900 or 3600, and 1 <= datapoints_to_alarm <= evaluation_periods."
  }
}

variable "acknowledged_checks" {
  description = "Names of advisory checks whose warning is intended here (README, \"Advisory checks\"). An acknowledged check stays silent and is listed in output.governance."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([for c in var.acknowledged_checks : contains([
      "web_acl_is_attached",
      "access_logging_is_on",
      "log_retention_is_bounded",
      "default_behavior_sets_security_headers",
      "viewer_tls_floor_is_enforced",
      "viewers_use_https",
      "custom_origins_use_https",
    ], c)])
    error_message = "acknowledged_checks names a check that does not exist. README \"Advisory checks\" lists them."
  }
}
