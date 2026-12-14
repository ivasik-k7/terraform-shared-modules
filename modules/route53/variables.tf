variable "create" {
  description = "Create the resources. false plans nothing and leaves every output null."
  type        = bool
  default     = true
  nullable    = false
}

variable "zones" {
  description = <<-EOT
    Hosted zones to create, keyed by a static name used in records, outputs and alarm names. A zone with vpc is private; without, public. $0.50 per zone per month for the first 25 zones of the account, $0.10 after; queries to a public zone are billed per million (COSTS.md), queries to a private zone are free.
      name               - the domain, e.g. shop.example.com. Changing it replaces the zone.
      comment            - empty: the provider's "Managed by Terraform".
      vpc                - { vpc_id, region } of this account: makes the zone private, and is the VPC it is created with. Fixed for the zone's life; add others in additional_vpcs.
      additional_vpcs    - more VPCs of this account, keyed by a static name: { vpc_id, region }.
      cross_account_vpcs - VPCs of other accounts, keyed by a static name: { vpc_id, region }. This module authorizes them; the VPC's owner associates them (output.vpc_association_requirements).
      delegation_set_id  - a reusable delegation set, public zones only. Fixed at creation.
      parent             - a public zone key of zones, or a name in existing_zones: the module writes this zone's NS records there, and its DS record once it is signed.
      force_destroy      - destroy deletes every record in the zone first. false: destroying a zone with records fails.
      query_logging      - public zones: log queries to a log group in us-east-1 the module creates (query_logging below). Private zones log through Resolver query logging (modules/route53-resolver); ignored for them.
      key_signing_keys   - public zones: DNSSEC key-signing keys, keyed by KSK name (3-128 letters, digits, underscores), at most two: { kms_key_arn, active }. The key is an ECC_NIST_P256 SIGN_VERIFY customer managed key in us-east-1 (output.kms_key_policy_requirements). A KSK's key is fixed: rotate by adding a second KSK.
      dnssec_signing     - with key_signing_keys: SIGNING, or NOT_SIGNING. Remove the parent's DS record and wait out its TTL before turning signing off.
      tags               - added to the zone's tags.
  EOT
  type = map(object({
    name    = string
    comment = optional(string, "")
    vpc = optional(object({
      vpc_id = string
      region = optional(string, "")
    }))
    additional_vpcs = optional(map(object({
      vpc_id = string
      region = optional(string, "")
    })), {})
    cross_account_vpcs = optional(map(object({
      vpc_id = string
      region = optional(string, "")
    })), {})
    delegation_set_id = optional(string, "")
    parent            = optional(string, "")
    force_destroy     = optional(bool, false)
    query_logging     = optional(bool, true)
    key_signing_keys = optional(map(object({
      kms_key_arn = string
      active      = optional(bool, true)
    })), {})
    dnssec_signing = optional(bool, true)
    tags           = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for k, z in var.zones : can(regex("^[A-Za-z0-9_.-]{1,64}$", k))])
    error_message = "zones keys must be 1-64 letters, digits, '.', '_' or '-': they name alarms and log groups."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : length(z.name) <= 255 ? can(regex("^([A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?\\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.?$", z.name)) : false])
    error_message = "zones[*].name must be a domain name (labels of letters, digits, '-' and '_', at most 63 characters each), with no wildcard."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : z.vpc != null ? true : length(z.additional_vpcs) + length(z.cross_account_vpcs) == 0])
    error_message = "additional_vpcs and cross_account_vpcs need vpc: a zone without vpc is public, and only a private zone has VPC associations."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : z.vpc == null ? true : z.delegation_set_id == "" && z.parent == "" && length(z.key_signing_keys) == 0])
    error_message = "delegation_set_id, parent and key_signing_keys are for public zones. Route 53 supports DNSSEC signing only for public hosted zones (https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec.html)."
  }

  validation {
    condition = alltrue(flatten([for z in values(var.zones) : [
      for v in concat(z.vpc == null ? [] : [z.vpc], values(z.additional_vpcs), values(z.cross_account_vpcs)) :
      can(regex("^vpc-[0-9a-f]{8,17}$", v.vpc_id)) ? (v.region == "" ? true : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", v.region))) : false
    ]]))
    error_message = "Every VPC needs a vpc_id like vpc-0123456789abcdef0, and a region that is empty (the provider's) or a Region code."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : length(z.key_signing_keys) <= 2])
    error_message = "A hosted zone has at most two key-signing keys (https://docs.aws.amazon.com/Route53/latest/APIReference/API_CreateKeySigningKey.html)."
  }

  validation {
    condition     = alltrue(flatten([for z in values(var.zones) : [for n in keys(z.key_signing_keys) : can(regex("^[A-Za-z0-9_]{3,128}$", n))]]))
    error_message = "key_signing_keys names are 3-128 letters, digits and underscores (CreateKeySigningKey Name)."
  }

  validation {
    condition = alltrue(flatten([for z in values(var.zones) : [
      for s in values(z.key_signing_keys) : can(regex("^arn:aws[a-z-]*:kms:us-east-1:[0-9]{12}:key/[A-Za-z0-9-]+$", s.kms_key_arn))
    ]]))
    error_message = "key_signing_keys[*].kms_key_arn must be a KMS key ARN (not an alias) in us-east-1: DNSSEC signing uses only a customer managed key in US East (N. Virginia) (https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec-cmk-requirements.html)."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : length(distinct([for s in values(z.key_signing_keys) : s.kms_key_arn])) == length(z.key_signing_keys)])
    error_message = "The two key-signing keys of a zone need different KMS keys: KeyManagementServiceArn must be unique for each KSK in a hosted zone."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : length(z.key_signing_keys) > 0 && z.dnssec_signing ? anytrue([for s in values(z.key_signing_keys) : s.active]) : true])
    error_message = "A signing zone needs an active key-signing key; with every KSK inactive Route 53 has nothing to sign with. Set dnssec_signing = false first."
  }

  validation {
    condition = alltrue([for k, z in var.zones : z.parent == "" ? true : (
      contains(keys(var.zones), z.parent)
      ? (z.parent != k ? (var.zones[z.parent].vpc == null ? endswith(lower(trimsuffix(z.name, ".")), ".${lower(trimsuffix(var.zones[z.parent].name, "."))}") : false) : false)
      : anytrue([for n in keys(var.existing_zones) : lower(trimsuffix(n, ".")) == lower(trimsuffix(z.parent, ".")) ? endswith(lower(trimsuffix(z.name, ".")), ".${lower(trimsuffix(n, "."))}") : false])
    )])
    error_message = "parent must be another public zone's key in zones, or a name in existing_zones, whose domain the zone is a subdomain of."
  }

  validation {
    condition     = alltrue([for z in values(var.zones) : length(z.comment) <= 256])
    error_message = "comment is at most 256 characters."
  }
}

variable "existing_zones" {
  description = "Hosted zones this module does not create but writes records into, as zone name => zone ID, e.g. { \"example.com\" = \"Z0123456789ABCDEFGHIJ\" }. Records and ACM validation records find their zone here by name, like the zones of var.zones; parent may name one. Names match without case or a trailing dot; modules/acm's existing_zones takes the same map."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for n, id in var.existing_zones : can(regex("^([A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?\\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.?$", n)) ? can(regex("^[A-Z0-9]{1,32}$", id)) : false])
    error_message = "existing_zones maps a domain name to a hosted zone ID like Z0123456789ABCDEFGHIJ (no /hostedzone/ prefix)."
  }
}

variable "zone_id" {
  description = "An existing hosted zone that takes every record and ACM validation record matching no zone of zones or existing_zones by name. Its name is unknown to the module, so a record routed here is not checked against it: the provider appends the zone's name to a name that does not end in it. Prefer existing_zones."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.zone_id == "" ? true : can(regex("^[A-Z0-9]{1,32}$", var.zone_id))
    error_message = "zone_id must be empty or a hosted zone ID like Z0123456789ABCDEFGHIJ."
  }
}

variable "records" {
  description = <<-EOT
    DNS records, keyed by a static name. modules/cloudfront's alias_records output is accepted as it is.
      zone           - a key of zones, a name in existing_zones, or a hosted zone ID. Empty: the zone whose name is the longest suffix of name, else zone_id. Two zones with that name (a public and a private one) need zone set.
      name           - a fully qualified name; relative to zone ("www", "" for the apex) only when zone is set. Changing it replaces the record.
      type           - A, AAAA, CAA, CNAME, DS, HTTPS, MX, NAPTR, NS, PTR, SOA, SPF, SRV, SSHFP, SVCB, TLSA or TXT.
      records, ttl   - the values, and their TTL (default_ttl when null). Or:
      alias          - { name, zone_id, evaluate_target_health }: an alias to an AWS resource or a record of the same zone. No ttl. Alias queries to CloudFront, ELB, API Gateway, S3 websites and VPC endpoints are free.
      set_identifier - required with a routing policy, and only then.
      weight | failover (PRIMARY, SECONDARY) | latency_region | geolocation | geoproximity | cidr | multivalue_answer - at most one routing policy. Latency queries cost $0.60, geo $0.70, IP-based $0.80 per million against $0.40 standard.
      health_check   - a key of health_checks, or a health check ID.
      allow_overwrite - take over a record that already exists instead of failing.
  EOT
  type = map(object({
    zone    = optional(string, "")
    name    = string
    type    = string
    ttl     = optional(number)
    records = optional(list(string), [])
    alias = optional(object({
      name                   = string
      zone_id                = string
      evaluate_target_health = optional(bool, false)
    }))
    set_identifier = optional(string, "")
    health_check   = optional(string, "")
    weight         = optional(number)
    failover       = optional(string, "")
    latency_region = optional(string, "")
    geolocation = optional(object({
      continent   = optional(string, "")
      country     = optional(string, "")
      subdivision = optional(string, "")
    }))
    geoproximity = optional(object({
      aws_region       = optional(string, "")
      local_zone_group = optional(string, "")
      bias             = optional(number)
      coordinates = optional(object({
        latitude  = string
        longitude = string
      }))
    }))
    cidr = optional(object({
      collection_id = string
      location_name = string
    }))
    multivalue_answer = optional(bool, false)
    allow_overwrite   = optional(bool, false)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for r in values(var.records) : contains(["A", "AAAA", "CAA", "CNAME", "DS", "HTTPS", "MX", "NAPTR", "NS", "PTR", "SOA", "SPF", "SRV", "SSHFP", "SVCB", "TLSA", "TXT"], r.type)])
    error_message = "records[*].type must be one of A, AAAA, CAA, CNAME, DS, HTTPS, MX, NAPTR, NS, PTR, SOA, SPF, SRV, SSHFP, SVCB, TLSA, TXT (upper case)."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.name == "" ? true : can(regex("^(\\*|[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?)(\\.[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?)*\\.?$", r.name))])
    error_message = "records[*].name must be a domain name, optionally starting with *. for a wildcard."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.name != "" ? true : r.zone != ""])
    error_message = "An apex record (name = \"\") needs zone: without it there is no name to find the zone by."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : (r.alias != null) != (length(r.records) > 0)])
    error_message = "Each record has exactly one of alias and records."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.alias == null ? true : r.ttl == null])
    error_message = "An alias record has no ttl: Route 53 uses the target's."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.ttl == null ? true : (r.ttl >= 0 ? r.ttl <= 2147483647 : false)])
    error_message = "records[*].ttl must be 0 to 2147483647 seconds."
  }

  validation {
    condition = alltrue([for r in values(var.records) : length(compact([
      r.weight == null ? "" : "weighted", r.failover, r.latency_region,
      r.geolocation == null ? "" : "geolocation", r.geoproximity == null ? "" : "geoproximity",
      r.cidr == null ? "" : "cidr", r.multivalue_answer ? "multivalue" : "",
    ])) <= 1])
    error_message = "A record has at most one routing policy: weight, failover, latency_region, geolocation, geoproximity, cidr or multivalue_answer."
  }

  validation {
    condition = alltrue([for r in values(var.records) : (length(compact([
      r.weight == null ? "" : "weighted", r.failover, r.latency_region,
      r.geolocation == null ? "" : "geolocation", r.geoproximity == null ? "" : "geoproximity",
      r.cidr == null ? "" : "cidr", r.multivalue_answer ? "multivalue" : "",
    ])) == 1) == (r.set_identifier != "")])
    error_message = "set_identifier goes with a routing policy, and a routing policy needs set_identifier: it tells apart the records of one name and type."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.weight == null ? true : (r.weight >= 0 ? r.weight <= 255 : false)])
    error_message = "records[*].weight must be 0 to 255."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : contains(["", "PRIMARY", "SECONDARY"], r.failover)])
    error_message = "records[*].failover must be PRIMARY or SECONDARY."
  }

  validation {
    condition     = alltrue([for r in values(var.records) : r.geoproximity == null ? true : (r.geoproximity.bias == null ? true : (r.geoproximity.bias >= -99 ? r.geoproximity.bias <= 99 : false))])
    error_message = "records[*].geoproximity.bias must be -99 to 99."
  }

  validation {
    condition = alltrue([for r in values(var.records) : r.zone == "" ? true : anytrue([
      contains(keys(var.zones), r.zone),
      contains([for n in keys(var.existing_zones) : lower(trimsuffix(n, "."))], lower(trimsuffix(r.zone, "."))),
      can(regex("^[A-Z0-9]{1,32}$", r.zone)),
    ])])
    error_message = "records[*].zone must be a key of zones, a name in existing_zones, or a hosted zone ID."
  }

  validation {
    condition = alltrue([for r in values(var.records) : r.health_check == "" ? true : anytrue([
      contains(keys(var.health_checks), r.health_check),
      can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", r.health_check)),
    ])])
    error_message = "records[*].health_check must be a key of health_checks or a health check ID."
  }
}

variable "default_ttl" {
  description = "TTL in seconds of records that set none. A DNSSEC-signed zone serves at most one week whatever the record says."
  type        = number
  default     = 300
  nullable    = false

  validation {
    condition     = var.default_ttl >= 0 ? var.default_ttl <= 2147483647 : false
    error_message = "default_ttl must be 0 to 2147483647 seconds."
  }
}

variable "acm_validation_records" {
  description = "modules/acm's validation_records output, unchanged: list of { domain, certificate, name, type, value }. The module writes each CNAME (allow_overwrite, so a record ACM already shares is taken over) into the public zone whose name is the longest suffix of domain, else zone_id. Records stay as long as the certificates: ACM re-checks them at every renewal. One record per domain: the same domain validated from two accounts is not supported."
  type = list(object({
    domain      = string
    certificate = string
    name        = string
    type        = string
    value       = string
  }))
  default  = []
  nullable = false

  validation {
    condition     = alltrue([for r in var.acm_validation_records : r.type == "CNAME"])
    error_message = "ACM DNS validation records are CNAMEs; pass modules/acm's validation_records unchanged."
  }

  validation {
    condition     = alltrue([for r in var.acm_validation_records : can(regex("^([A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?\\.)+[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.?$", r.domain))])
    error_message = "acm_validation_records[*].domain must be the validated domain name without the wildcard prefix, as modules/acm emits it."
  }
}

variable "delegation_ttl" {
  description = "TTL in seconds of the NS and DS records the module writes into a parent zone. Lower is a faster rollback; the parent's resolvers cache it this long."
  type        = number
  default     = 3600
  nullable    = false

  validation {
    condition     = var.delegation_ttl >= 60 ? var.delegation_ttl <= 172800 : false
    error_message = "delegation_ttl must be 60 to 172800 seconds."
  }
}

variable "health_checks" {
  description = <<-EOT
    Route 53 health checks, keyed by a static name, which becomes the Name tag (with name_prefix) the console and alarms show. A record names one by key. Per month: $0.50 for an AWS endpoint, $0.75 for another, plus $1.00 (AWS) or $2.00 (other) for each of HTTPS, string matching, request_interval = 10 and measure_latency; up to 50 checks of AWS endpoints in the account are free.
      type                   - HTTP, HTTPS, HTTP_STR_MATCH, HTTPS_STR_MATCH, TCP, CALCULATED or CLOUDWATCH_METRIC. Changing it replaces the check.
      fqdn, ip_address, port, resource_path - the endpoint; one of fqdn and ip_address.
      search_string          - for the _STR_MATCH types: text that must be in the first 5,120 bytes of the body.
      request_interval       - 30, or 10 (fast, billed). Changing it replaces the check.
      failure_threshold      - 1 to 10 consecutive results that flip the status.
      measure_latency        - billed. Changing it replaces the check.
      regions                - empty: every checker Region; else at least three.
      children, child_health_threshold - CALCULATED: keys of the other (not calculated) checks here, or health check IDs, and how many must be healthy.
      cloudwatch_alarm_name, cloudwatch_alarm_region - CLOUDWATCH_METRIC: the alarm whose state is the check's.
      insufficient_data_health_status - CLOUDWATCH_METRIC: Healthy, Unhealthy or LastKnownStatus.
      invert, disabled, enable_sni, tags
  EOT
  type = map(object({
    type                            = string
    fqdn                            = optional(string, "")
    ip_address                      = optional(string, "")
    port                            = optional(number, 0)
    resource_path                   = optional(string, "")
    search_string                   = optional(string, "")
    request_interval                = optional(number, 30)
    failure_threshold               = optional(number, 3)
    measure_latency                 = optional(bool, false)
    invert                          = optional(bool, false)
    disabled                        = optional(bool, false)
    enable_sni                      = optional(bool)
    regions                         = optional(list(string), [])
    children                        = optional(list(string), [])
    child_health_threshold          = optional(number, 1)
    cloudwatch_alarm_name           = optional(string, "")
    cloudwatch_alarm_region         = optional(string, "")
    insufficient_data_health_status = optional(string, "")
    tags                            = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for k, h in var.health_checks : can(regex("^[A-Za-z0-9_.-]{1,64}$", k))])
    error_message = "health_checks keys must be 1-64 letters, digits, '.', '_' or '-': they name the check and its alarm."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : contains(["HTTP", "HTTPS", "HTTP_STR_MATCH", "HTTPS_STR_MATCH", "TCP", "CALCULATED", "CLOUDWATCH_METRIC"], h.type)])
    error_message = "health_checks[*].type must be HTTP, HTTPS, HTTP_STR_MATCH, HTTPS_STR_MATCH, TCP, CALCULATED or CLOUDWATCH_METRIC."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : contains(["CALCULATED", "CLOUDWATCH_METRIC"], h.type) ? true : (h.fqdn != "" || h.ip_address != "")])
    error_message = "An endpoint health check (HTTP, HTTPS, the _STR_MATCH types, TCP) needs fqdn or ip_address."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : h.type == "TCP" ? h.port > 0 : true])
    error_message = "A TCP health check needs port."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : endswith(h.type, "_STR_MATCH") == (h.search_string != "")])
    error_message = "search_string is required for, and only for, HTTP_STR_MATCH and HTTPS_STR_MATCH."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : contains([10, 30], h.request_interval) ? (h.failure_threshold >= 1 ? h.failure_threshold <= 10 : false) : false])
    error_message = "request_interval must be 10 or 30, and failure_threshold 1 to 10."
  }

  validation {
    condition = alltrue([for h in values(var.health_checks) : length(h.regions) == 0 ? true : (length(h.regions) >= 3 ? alltrue([
      for r in h.regions : contains(["us-east-1", "us-west-1", "us-west-2", "eu-west-1", "ap-southeast-1", "ap-southeast-2", "ap-northeast-1", "sa-east-1"], r)
    ]) : false)])
    error_message = "regions must be empty or at least three of us-east-1, us-west-1, us-west-2, eu-west-1, ap-southeast-1, ap-southeast-2, ap-northeast-1, sa-east-1."
  }

  validation {
    condition = alltrue([for h in values(var.health_checks) : h.type != "CALCULATED" ? length(h.children) == 0 : (
      length(h.children) > 0 ? (length(h.children) <= 256 ? (h.child_health_threshold >= 0 ? h.child_health_threshold <= length(h.children) : false) : false) : false
    )])
    error_message = "A CALCULATED check needs 1-256 children and a child_health_threshold no larger than their number; other types take no children."
  }

  validation {
    condition = alltrue(flatten([for h in values(var.health_checks) : [for c in h.children :
      contains(keys(var.health_checks), c) ? var.health_checks[c].type != "CALCULATED" : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", c))
    ]]))
    error_message = "children must be keys of non-calculated checks in health_checks, or health check IDs."
  }

  validation {
    condition = alltrue([for h in values(var.health_checks) : h.type == "CLOUDWATCH_METRIC" ? (
      h.cloudwatch_alarm_name != "" ? can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", h.cloudwatch_alarm_region)) : false
      ) : (h.cloudwatch_alarm_name == "" ? h.insufficient_data_health_status == "" : false)
    ])
    error_message = "A CLOUDWATCH_METRIC check needs cloudwatch_alarm_name and cloudwatch_alarm_region; other types take neither, nor insufficient_data_health_status."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : contains(["", "Healthy", "Unhealthy", "LastKnownStatus"], h.insufficient_data_health_status)])
    error_message = "insufficient_data_health_status must be Healthy, Unhealthy or LastKnownStatus."
  }

  validation {
    condition     = alltrue([for h in values(var.health_checks) : h.port >= 0 ? h.port <= 65535 : false])
    error_message = "port must be 1-65535, or 0 for the type's default."
  }
}

variable "query_logging" {
  description = <<-EOT
    Settings for the query logs of public zones with query_logging (the default). The module creates one log group per zone, /aws/route53/<zone name>, in us-east-1 (Route 53 publishes only there), and one CloudWatch Logs resource policy for route53.amazonaws.com. Ingestion is $0.50 per GB and storage $0.03 per GB-month in us-east-1: retention is the line that grows.
      retention_days       - 0 keeps logs forever.
      kms_key_arn          - a customer managed key in us-east-1 for the log groups; output.kms_key_policy_requirements.
      resource_policy      - false: the account already has a policy allowing route53.amazonaws.com to write to these log groups (output.query_logging_resource_policy). An account has at most 10 resource policies per Region.
      resource_policy_name - empty: route53-query-logging-<hash of the logged zone names>, or <name_prefix>-route53-query-logging.
  EOT
  type = object({
    retention_days       = optional(number, 30)
    kms_key_arn          = optional(string, "")
    resource_policy      = optional(bool, true)
    resource_policy_name = optional(string, "")
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains([0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.query_logging.retention_days)
    error_message = "query_logging.retention_days must be 0 or a retention period CloudWatch Logs accepts."
  }

  validation {
    condition     = var.query_logging.kms_key_arn == "" ? true : can(regex("^arn:aws[a-z-]*:kms:us-east-1:[0-9]{12}:key/[A-Za-z0-9-]+$", var.query_logging.kms_key_arn))
    error_message = "query_logging.kms_key_arn must be empty or a KMS key ARN in us-east-1, where the log groups are."
  }

  validation {
    condition     = var.query_logging.resource_policy_name == "" ? true : can(regex("^[A-Za-z0-9_./-]{1,255}$", var.query_logging.resource_policy_name))
    error_message = "query_logging.resource_policy_name must be 1-255 letters, digits, '_', '.', '/' or '-'."
  }
}

variable "alarm_actions" {
  description = "SNS topic ARNs every alarm notifies, on ALARM and on OK. The alarms are in us-east-1 (where Route 53 publishes its metrics): one per health check (HealthCheckStatus below 1) and two per DNSSEC-signing zone (DNSSECInternalFailure, DNSSECKeySigningKeysNeedingAction). Empty: no alarms. At most 5 (PutMetricAlarm's limit). $0.10 per alarm per month."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for a in var.alarm_actions : can(regex("^arn:aws[a-z-]*:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]{1,256}(\\.fifo)?$", a))])
    error_message = "Every alarm_actions entry must be an SNS topic ARN."
  }

  validation {
    condition     = length(var.alarm_actions) <= 5
    error_message = "alarm_actions takes at most 5 topics: PutMetricAlarm accepts no more (https://docs.aws.amazon.com/AmazonCloudWatch/latest/APIReference/API_PutMetricAlarm.html)."
  }
}

variable "name_prefix" {
  description = "Prefix for health check Name tags, alarm names and the query-logging resource policy name, so two calls in one account do not collide."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.name_prefix == "" ? true : can(regex("^[A-Za-z0-9_-]{1,32}$", var.name_prefix))
    error_message = "name_prefix must be empty or 1-32 letters, digits, '_' or '-'."
  }
}

variable "tags" {
  description = "Tags for every resource that takes them: zones, health checks, log groups, alarms. The module adds ManagedBy and Module last, so they cannot be overridden."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "acknowledged_checks" {
  description = "Names of advisory checks whose warning is intended here (README, \"Advisory checks\"). An acknowledged check stays silent and is listed in output.governance."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([for c in var.acknowledged_checks : contains([
      "public_zones_log_queries",
      "public_zones_are_dnssec_signed",
      "failures_are_alarmed",
      "zones_keep_their_records",
      "query_log_retention_is_bounded",
    ], c)])
    error_message = "acknowledged_checks names a check that does not exist. README \"Advisory checks\" lists them."
  }
}
