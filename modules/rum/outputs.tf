# Resources: what callers wire to their other resources.

output "app_monitor" {
  description = "The app monitor: id (the application ID the web client sends with), arn, name (the application_name dimension of AWS/RUM metrics), region, and cw_log_group (the log group RUM created for the event copies, or null without cw_log_enabled; known after the apply)."
  value = !local.create ? null : {
    id           = local.app_monitor_id
    arn          = local.app_monitor_arn
    name         = var.name
    region       = local.region
    cw_log_group = var.cw_log_enabled ? one(aws_rum_app_monitor.this[*].cw_log_group) : null
  }
}

output "identity_pool" {
  description = "With authorization.mode = cognito, the identity pool and guest role the module created: { id, arn, guest_role_arn, guest_role_name }. Null in the other modes."
  value = !local.create_pool ? null : {
    id              = one(aws_cognito_identity_pool.this[*].id)
    arn             = one(aws_cognito_identity_pool.this[*].arn)
    guest_role_arn  = one(aws_iam_role.guest[*].arn)
    guest_role_name = one(aws_iam_role.guest[*].name)
  }
}

output "alarms" {
  description = "Per alarm that is on: { name, arn, severity, topic_arn }. Empty without alarm_topic_arns."
  value = !local.create ? null : { for k, a in local.alarms : k => {
    name      = aws_cloudwatch_metric_alarm.this[k].alarm_name
    arn       = aws_cloudwatch_metric_alarm.this[k].arn
    severity  = a.config.severity
    topic_arn = var.alarm_topic_arns[a.config.severity]
  } }
}

# Contracts: facts another team acts on, as data rather than prose.

output "web_client_config" {
  description = "Everything the shell's build needs to start the CloudWatch RUM web client, none of it secret: application_id, application_version, region, endpoint, identity_pool_id (null with app_credentials), guest_role_arn (only for an existing pool on the basic flow), session_sample_rate, telemetries, allow_cookies, enable_xray, record_resource_url, script_url (null with npm), and config: the same settings as the web client's camelCase configuration object, ready for jsonencode. With npm: new AwsRum(application_id, application_version, region, config). application_id and identity_pool_id are known after the first apply."
  value = !local.create ? null : {
    application_id      = local.app_monitor_id
    application_version = var.web_client.application_version
    region              = local.region
    endpoint            = local.dataplane_endpoint
    authorization       = local.mode
    identity_pool_id    = local.identity_pool_id
    guest_role_arn      = local.guest_role_arn
    session_sample_rate = var.session_sample_rate
    telemetries         = var.telemetries
    allow_cookies       = var.allow_cookies
    enable_xray         = var.enable_xray
    record_resource_url = var.record_resource_urls
    script_url          = var.web_client.delivery == "npm" ? null : local.script_url
    config              = local.client_config
  }
}

output "web_client_snippet" {
  description = "With web_client.delivery = cdn or self_hosted, the inline loader to put first in the shell's <head> as <script>SNIPPET</script>, byte for byte: csp_sources.script_src carries its sha256 hash, so any change (whitespace included) makes the browser refuse it. Null with npm. Known after the first apply."
  value       = local.snippet
}

output "csp_sources" {
  description = "The origins the web client needs in the site's Content-Security-Policy: { connect_src, script_src }. connect_src: the RUM data plane of the Region, plus Cognito Identity with an identity pool and STS with the basic flow. script_src: empty with npm; with cdn or self_hosted, where cwr.js comes from and the snippet's 'sha256-...' hash. Add them to the existing directives, for example modules/cloudfront's security_headers.content_security_policy. connect_src is known at plan; the hash after the first apply."
  value       = !local.create ? null : local.csp_sources
}

output "put_events_policy" {
  description = "Identity policy (JSON) allowing rum:PutRumEvents on this app monitor only. With authorization.mode = cognito the module attaches it to its guest role; otherwise attach it to the role whose credentials the browser uses (the existing pool's unauthenticated role, or the role your backend vends)."
  value       = !local.create ? null : local.put_events_policy
}

output "extended_metric_definitions" {
  description = "With extended_metrics.page_ids, the per-page metric definitions RUM needs, which the provider cannot create: { destination, definitions, definitions_json, command }. Write definitions_json to definitions.json and run command once after the apply (and again after page_ids or metrics change; delete stale ones with batch-delete-rum-metric-definitions). Null without page_ids."
  value = !local.extended_metrics_on ? null : {
    destination      = "CloudWatch"
    definitions      = local.extended_metric_definitions
    definitions_json = jsonencode(local.extended_metric_definitions)
    command          = "aws rum batch-create-rum-metric-definitions --region ${local.region} --app-monitor-name ${var.name} --destination CloudWatch --metric-definitions file://definitions.json"
  }
}

output "deployer_requirements" {
  description = "IAM the principal running Terraform needs for this module, as an identity policy: the app monitor, its metrics destination, the identity pool and guest role (cognito mode; PassRole only to Cognito, and CreateRole only with the boundary when one is set), the alarms, and logs:PutResourcePolicy with cw_log_enabled. Attach iam_policy to the HCP Terraform apply role."
  value = !local.create ? null : {
    iam_policy = jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [{
          Sid      = "AppMonitor"
          Effect   = "Allow"
          Action   = ["rum:CreateAppMonitor", "rum:GetAppMonitor", "rum:UpdateAppMonitor", "rum:DeleteAppMonitor", "rum:TagResource", "rum:UntagResource", "rum:ListTagsForResource"]
          Resource = local.app_monitor_arn
        }],
        !local.extended_metrics_on ? [] : [{
          Sid      = "MetricsDestination"
          Effect   = "Allow"
          Action   = ["rum:PutRumMetricsDestination", "rum:DeleteRumMetricsDestination", "rum:ListRumMetricsDestinations"]
          Resource = local.app_monitor_arn
        }],
        # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-permissions.html
        !var.cw_log_enabled ? [] : [{
          Sid      = "EventCopiesToLogs"
          Effect   = "Allow"
          Action   = ["logs:PutResourcePolicy"]
          Resource = "*"
        }],
        [for st in [
          {
            Sid      = "IdentityPool"
            Effect   = "Allow"
            Action   = ["cognito-identity:CreateIdentityPool", "cognito-identity:DescribeIdentityPool", "cognito-identity:UpdateIdentityPool", "cognito-identity:DeleteIdentityPool", "cognito-identity:SetIdentityPoolRoles", "cognito-identity:GetIdentityPoolRoles", "cognito-identity:TagResource", "cognito-identity:UntagResource", "cognito-identity:ListTagsForResource"]
            Resource = "arn:${local.partition}:cognito-identity:${local.region}:${local.account_id}:identitypool/*"
          },
          merge(
            {
              Sid      = "GuestRole"
              Effect   = "Allow"
              Action   = ["iam:CreateRole", "iam:GetRole", "iam:DeleteRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole", "iam:ListRoleTags", "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole", "iam:PutRolePermissionsBoundary"]
              Resource = "arn:${local.partition}:iam::${local.account_id}:role${var.guest_role.path}${local.role_name}"
            },
            var.guest_role.permissions_boundary_arn == "" ? {} : { Condition = { StringEquals = { "iam:PermissionsBoundary" = var.guest_role.permissions_boundary_arn } } },
          ),
          {
            Sid       = "PassGuestRoleToCognito"
            Effect    = "Allow"
            Action    = ["iam:PassRole"]
            Resource  = "arn:${local.partition}:iam::${local.account_id}:role${var.guest_role.path}${local.role_name}"
            Condition = { StringEquals = { "iam:PassedToService" = "cognito-identity.amazonaws.com" } }
          },
        ] : st if local.create_pool],
        length(local.alarms) == 0 ? [] : [{
          Sid      = "Alarms"
          Effect   = "Allow"
          Action   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:DescribeAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource"]
          Resource = "arn:${local.partition}:cloudwatch:${local.region}:${local.account_id}:alarm:rum-${var.name}-*"
        }],
      )
    })
  }
}

output "governance" {
  description = "The posture as data: assert on it in tests, diff it in a change review."
  value = !local.create ? null : {
    region               = local.region
    domains              = var.domains
    authorization        = local.mode
    auth_flow            = local.mode == "app_credentials" ? "credentials_from_the_application" : (local.classic_flow ? "cognito_basic" : "cognito_enhanced")
    identity_pool_by     = local.mode == "cognito" ? "module" : (local.mode == "existing_identity_pool" ? "caller" : "none")
    guest_permissions    = ["rum:PutRumEvents on ${local.app_monitor_arn}"]
    session_sample_rate  = var.session_sample_rate
    telemetries          = sort(var.telemetries)
    allow_cookies        = var.allow_cookies
    record_resource_urls = var.record_resource_urls
    enable_xray          = var.enable_xray
    custom_events        = var.custom_events
    page_filter          = length(var.pages.included) > 0 ? "included_only" : (length(var.pages.excluded) > 0 ? "excluded" : "all_pages")
    event_retention      = "RUM keeps events 30 days and then deletes them."
    cw_log_copy          = var.cw_log_enabled ? "Every event is also copied to a log group RUM creates with 30 days' retention; this module does not manage that group." : "off"
    web_client_delivery  = var.web_client.delivery
    web_client_version   = var.web_client.delivery == "cdn" ? var.web_client.version : null
    extended_metrics     = length(local.extended_metric_definitions)
    alarms               = { for k, a in local.alarms : k => a.config.severity }
    acknowledged_checks  = sort(var.acknowledged_checks)
  }
}

output "verify_commands" {
  description = "AWS CLI commands to run from CloudShell after an apply: the app monitor's configuration, the identity pool's guest role, whether sessions are arriving, the site's CSP header, the metrics destination and the alarms."
  value = !local.create ? null : {
    app_monitor   = "aws rum get-app-monitor --region ${local.region} --name ${var.name} --query 'AppMonitor.{State:State,Id:Id,Domains:DomainList,Config:AppMonitorConfiguration,CustomEvents:CustomEvents.Status,Logs:DataStorage.CwLog}'"
    identity_pool = local.uses_pool ? "aws cognito-identity get-identity-pool-roles --region ${local.region} --identity-pool-id ${coalesce(local.identity_pool_id, "<identity-pool-id>")}" : null
    sessions      = "aws cloudwatch get-metric-statistics --region ${local.region} --namespace AWS/RUM --metric-name SessionCount --dimensions Name=application_name,Value=${var.name} --start-time $(date -u -d '-1 hour' +%FT%TZ) --end-time $(date -u +%FT%TZ) --period 300 --statistics Sum   # no datapoints after real traffic: the web client is not reporting"
    csp_header    = try("curl -sSI https://${[for d in var.domains : d if !startswith(d, "*.")][0]}/ | grep -i '^content-security-policy'", null)
    destinations  = local.extended_metrics_on ? "aws rum list-rum-metrics-destinations --region ${local.region} --app-monitor-name ${var.name}" : null
    alarms        = length(local.alarms) > 0 ? "aws cloudwatch describe-alarms --region ${local.region} --alarm-name-prefix rum-${var.name}- --query 'MetricAlarms[].[AlarmName,StateValue]' --output table" : null
  }
}
