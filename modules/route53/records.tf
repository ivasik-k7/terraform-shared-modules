resource "aws_route53_record" "this" {
  for_each = local.records

  zone_id         = local.record_zone_id[each.key]
  name            = each.value.name
  type            = each.value.type
  ttl             = each.value.alias == null ? coalesce(each.value.ttl, var.default_ttl) : null
  records         = length(each.value.records) > 0 ? each.value.records : null
  set_identifier  = each.value.set_identifier != "" ? each.value.set_identifier : null
  health_check_id = each.value.health_check != "" ? lookup(local.health_check_ids, each.value.health_check, each.value.health_check) : null
  allow_overwrite = each.value.allow_overwrite

  multivalue_answer_routing_policy = each.value.multivalue_answer ? true : null

  dynamic "alias" {
    for_each = each.value.alias == null ? [] : [each.value.alias]
    content {
      name                   = alias.value.name
      zone_id                = alias.value.zone_id
      evaluate_target_health = alias.value.evaluate_target_health
    }
  }

  dynamic "weighted_routing_policy" {
    for_each = each.value.weight == null ? [] : [each.value.weight]
    content {
      weight = weighted_routing_policy.value
    }
  }

  dynamic "failover_routing_policy" {
    for_each = each.value.failover == "" ? [] : [each.value.failover]
    content {
      type = failover_routing_policy.value
    }
  }

  dynamic "latency_routing_policy" {
    for_each = each.value.latency_region == "" ? [] : [each.value.latency_region]
    content {
      region = latency_routing_policy.value
    }
  }

  dynamic "geolocation_routing_policy" {
    for_each = each.value.geolocation == null ? [] : [each.value.geolocation]
    content {
      continent   = geolocation_routing_policy.value.continent != "" ? geolocation_routing_policy.value.continent : null
      country     = geolocation_routing_policy.value.country != "" ? geolocation_routing_policy.value.country : null
      subdivision = geolocation_routing_policy.value.subdivision != "" ? geolocation_routing_policy.value.subdivision : null
    }
  }

  dynamic "geoproximity_routing_policy" {
    for_each = each.value.geoproximity == null ? [] : [each.value.geoproximity]
    content {
      aws_region       = geoproximity_routing_policy.value.aws_region != "" ? geoproximity_routing_policy.value.aws_region : null
      local_zone_group = geoproximity_routing_policy.value.local_zone_group != "" ? geoproximity_routing_policy.value.local_zone_group : null
      bias             = geoproximity_routing_policy.value.bias

      dynamic "coordinates" {
        for_each = geoproximity_routing_policy.value.coordinates == null ? [] : [geoproximity_routing_policy.value.coordinates]
        content {
          latitude  = coordinates.value.latitude
          longitude = coordinates.value.longitude
        }
      }
    }
  }

  dynamic "cidr_routing_policy" {
    for_each = each.value.cidr == null ? [] : [each.value.cidr]
    content {
      collection_id = cidr_routing_policy.value.collection_id
      location_name = cidr_routing_policy.value.location_name
    }
  }

  lifecycle {
    precondition {
      condition     = local.record_zone_ref[each.key] != "none"
      error_message = "records[\"${each.key}\"] (${each.value.name}) matches no zone: its name ends in no name of zones or existing_zones, and zone_id is empty. Set zone, or add the zone to existing_zones."
    }
    precondition {
      condition     = local.record_zone_ref[each.key] != "ambiguous"
      error_message = "records[\"${each.key}\"] (${each.value.name}) matches two zones of the same name (a public and a private one): set zone."
    }
  }
}

# ACM re-checks these at every renewal, so they live as long as the certificates.
resource "aws_route53_record" "acm_validation" {
  for_each = local.acm_records

  zone_id         = local.acm_zone_id[each.key]
  name            = each.value.name
  type            = each.value.type
  ttl             = local.acm_ttl
  records         = [each.value.value]
  allow_overwrite = true

  lifecycle {
    precondition {
      condition     = local.acm_zone_ref[each.key] != "none"
      error_message = "The ACM validation record for ${each.key} matches no public zone: no name of zones (public) or existing_zones is a suffix of it, and zone_id is empty. Add its zone to existing_zones."
    }
    precondition {
      condition     = local.acm_zone_ref[each.key] != "ambiguous"
      error_message = "The ACM validation record for ${each.key} matches two public zones of the same name; keep one of them out of zones and existing_zones."
    }
  }
}

resource "aws_route53_record" "delegation" {
  for_each = local.delegated_zones

  zone_id = local.parent_zone_id[each.key]
  name    = each.value.name
  type    = "NS"
  ttl     = var.delegation_ttl
  records = aws_route53_zone.public[each.key].name_servers
}

# The chain of trust: written after signing is on, and removed before it goes off.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec-enable-signing.html
resource "aws_route53_record" "ds" {
  for_each = local.ds_zones

  zone_id = local.parent_zone_id[each.key]
  name    = each.value.name
  type    = "DS"
  ttl     = var.delegation_ttl
  records = [for n, s in each.value.key_signing_keys : aws_route53_key_signing_key.this["${each.key}/${n}"].ds_record if s.active]

  depends_on = [aws_route53_hosted_zone_dnssec.this]
}
