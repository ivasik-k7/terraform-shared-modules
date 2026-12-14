# Properties of the module, one run each. Plans against mocked providers: no
# credentials, no cost. A mock cannot show a replacement or run a canary.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

mock_provider "archive" {}

# Fully configured, so no advisory check fires.
variables {
  name = "shop"
  canaries = {
    home = { kind = "heartbeat", urls = ["https://www.example.com/"], duration_alarm_ms = 8000 }
    shell = {
      kind           = "mfe"
      shell_url      = "https://www.example.com/"
      shell_selector = "#root"
      remote_entries = {
        catalog  = "https://www.example.com/catalog/remoteEntry.js"
        checkout = "https://www.example.com/checkout/mf-manifest.json"
      }
      schedule       = "rate(1 minute)"
      alarm_severity = "critical"
    }
    api = {
      kind     = "api"
      requests = { health = { url = "https://api.example.com/health", body_contains = "ok" } }
      region   = "us-east-1"
    }
    internal = {
      kind                   = "heartbeat"
      urls                   = ["https://orders.internal.example.com/healthz"]
      vpc_subnet_ids         = ["subnet-0123456789abcdef0"]
      vpc_security_group_ids = ["sg-0123456789abcdef0"]
      alarm_severity         = "warning"
    }
    login = {
      kind            = "script"
      script          = { file = "./tests/fixtures/journey.js" }
      environment     = { LOGIN_SECRET_ARN = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:shop/login-AbCdEf" }
      secret_arns     = ["arn:aws:secretsmanager:eu-west-2:111122223333:secret:shop/login-AbCdEf"]
      schedule        = "rate(15 minutes)"
      timeout_seconds = 120
      retries         = 1
      active_tracing  = true
      tags            = { Journey = "login" }
    }
    nightly = {
      kind            = "script"
      runtime_version = "syn-nodejs-playwright-9.0"
      script = {
        s3_bucket  = "shop-canary-code"
        s3_key     = "nightly/checkout.zip"
        s3_version = "v3"
        handler    = "checkout.handler"
      }
      schedule        = "cron(0 2 * * ? *)"
      timeout_seconds = 300
      alarm_severity  = "info"
    }
  }
  artifacts = { kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555" }
  logs = {
    kms_key_arns = {
      "eu-west-2" = "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666"
      "us-east-1" = "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777"
    }
  }
  alarm_topic_arns = {
    info     = "arn:aws:sns:eu-west-2:111122223333:signals-info"
    warning  = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high     = "arn:aws:sns:eu-west-2:111122223333:signals-high"
    critical = "arn:aws:sns:eu-west-2:111122223333:signals-critical"
  }
  tags = { CostCentre = "cc-1234" }
}

run "canaries_are_named_after_the_module_and_key_and_run_in_the_region_asked" {
  command = plan

  assert {
    condition = alltrue([
      aws_synthetics_canary.this["home"].name == "shop-home",
      aws_synthetics_canary.this["home"].region == "eu-west-2",
      aws_synthetics_canary.this["api"].region == "us-east-1",
      aws_iam_role.canary["api"].name == "shop-api-canary",
    ])
    error_message = "Canaries are <name>-<key>, in the provider's Region unless region is set; roles are <name>-<key>-canary."
  }
}

run "generated_kinds_are_packaged_in_the_puppeteer_layout_with_their_handler" {
  command = plan

  assert {
    condition = alltrue([
      one(archive_file.code["home"].source).filename == "nodejs/node_modules/heartbeat.js",
      one(archive_file.code["shell"].source).filename == "nodejs/node_modules/mfe.js",
      one(archive_file.code["api"].source).filename == "nodejs/node_modules/api.js",
      aws_synthetics_canary.this["home"].handler == "heartbeat.handler",
      aws_synthetics_canary.this["shell"].handler == "mfe.handler",
      aws_synthetics_canary.this["home"].zip_file == archive_file.code["home"].output_path,
      aws_synthetics_canary.this["home"].runtime_version == "syn-nodejs-puppeteer-19.0",
    ])
    error_message = "Generated scripts go to nodejs/node_modules/<kind>.js with handler <kind>.handler, on the default Puppeteer runtime."
  }
}

run "a_script_file_is_packaged_and_an_s3_script_is_taken_as_is" {
  command = plan

  assert {
    condition = alltrue([
      one(archive_file.code["login"].source).filename == "nodejs/node_modules/journey.js",
      aws_synthetics_canary.this["login"].handler == "journey.handler",
      !contains(keys(archive_file.code), "nightly"),
      aws_synthetics_canary.this["nightly"].zip_file == null,
      aws_synthetics_canary.this["nightly"].s3_bucket == "shop-canary-code",
      aws_synthetics_canary.this["nightly"].s3_version == "v3",
      aws_synthetics_canary.this["nightly"].handler == "checkout.handler",
      aws_synthetics_canary.this["nightly"].runtime_version == "syn-nodejs-playwright-9.0",
    ])
    error_message = "script.file is zipped as nodejs/node_modules/<file>; script.s3_* passes the caller's zip, handler and runtime through."
  }
}

# The provider re-reads zip_file only when the path string changes; this is
# what makes a script change reach the canary.
run "the_zip_path_carries_the_scripts_content_hash" {
  command = plan

  assert {
    condition = alltrue([for k in ["home", "shell", "api", "login"] : strcontains(
      archive_file.code[k].output_path,
      "/.terraform/synthetics/shop-${k}-${aws_synthetics_canary.this[k].region}-${substr(sha256(one(archive_file.code[k].source).content), 0, 16)}.zip",
    )])
    error_message = "Each zip path is <canary>-<region>-<first 16 hex of the content's SHA-256>.zip."
  }
}

run "the_mfe_script_checks_the_shell_and_each_remote_by_its_content_type" {
  command = plan

  assert {
    condition = alltrue([
      strcontains(one(archive_file.code["shell"].source).content, "require('@aws/synthetics-puppeteer')"),
      strcontains(one(archive_file.code["shell"].source).content, "\"selector\":\"#root\""),
      strcontains(one(archive_file.code["shell"].source).content, "{\"content_types\":[\"application/json\"],\"step\":\"remote checkout\",\"url\":\"https://www.example.com/checkout/mf-manifest.json\"}"),
      strcontains(one(archive_file.code["shell"].source).content, "{\"content_types\":[\"application/javascript\",\"text/javascript\",\"application/x-javascript\"],\"step\":\"remote catalog\""),
    ])
    error_message = "The mfe script carries the shell URL and selector, expects JSON from a manifest and JavaScript from a remote entry."
  }
}

run "each_role_grants_only_what_its_canary_uses" {
  command = plan

  assert {
    condition = alltrue([
      jsonencode([for s in jsondecode(aws_iam_role_policy.canary["home"].policy).Statement : s.Sid]) == jsonencode(["WriteArtifacts", "LocateArtifactBucket", "ListBuckets", "WriteLogs", "PublishMetrics", "EncryptArtifacts"]),
      jsonencode([for s in jsondecode(aws_iam_role_policy.canary["internal"].policy).Statement : s.Sid]) == jsonencode(["WriteArtifacts", "LocateArtifactBucket", "ListBuckets", "WriteLogs", "PublishMetrics", "EncryptArtifacts", "VpcNetworkInterfaces"]),
      jsonencode([for s in jsondecode(aws_iam_role_policy.canary["login"].policy).Statement : s.Sid]) == jsonencode(["WriteArtifacts", "LocateArtifactBucket", "ListBuckets", "WriteLogs", "PublishMetrics", "EncryptArtifacts", "Tracing", "ReadSecrets"]),
    ])
    error_message = "Every role writes artifacts, logs and metrics; ENI rights only in a VPC, X-Ray only with tracing, secrets only when named."
  }

  assert {
    condition = alltrue([
      jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[0].Resource == "arn:aws:s3:::shop-synthetics-111122223333-eu-west-2/shop-home/*",
      jsondecode(aws_iam_role_policy.canary["api"].policy).Statement[3].Resource == "arn:aws:logs:us-east-1:111122223333:log-group:/aws/lambda/cwsyn-shop-api-*",
      !contains(jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[3].Action, "logs:CreateLogGroup"),
      jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[4].Condition.StringEquals["cloudwatch:namespace"] == "CloudWatchSynthetics",
      jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[5].Condition.StringEquals["kms:ViaService"] == "s3.eu-west-2.amazonaws.com",
      jsonencode(jsondecode(aws_iam_role_policy.canary["login"].policy).Statement[7].Resource) == jsonencode(["arn:aws:secretsmanager:eu-west-2:111122223333:secret:shop/login-AbCdEf"]),
    ])
    error_message = "Artifacts only under the canary's prefix, logs only in its own groups (which it may not create), metrics only in CloudWatchSynthetics, the key only through S3, only the named secrets."
  }
}

run "artifacts_go_to_a_private_tls_only_encrypted_bucket_that_expires_them" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket.artifacts[0].bucket == "shop-synthetics-111122223333-eu-west-2",
      one(one(aws_s3_bucket_server_side_encryption_configuration.artifacts[0].rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms",
      aws_s3_bucket_lifecycle_configuration.artifacts[0].rule[0].expiration[0].days == 31,
      aws_s3_bucket_public_access_block.artifacts[0].restrict_public_buckets,
      aws_s3_bucket_ownership_controls.artifacts[0].rule[0].object_ownership == "BucketOwnerEnforced",
      jsondecode(aws_s3_bucket_policy.artifacts[0].policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false",
      aws_synthetics_canary.this["home"].artifact_s3_location == "s3://shop-synthetics-111122223333-eu-west-2/shop-home",
      aws_synthetics_canary.this["home"].artifact_config[0].s3_encryption[0].encryption_mode == "SSE_KMS",
      aws_synthetics_canary.this["home"].success_retention_period == 7,
      aws_synthetics_canary.this["home"].failure_retention_period == 31,
      output.artifact_bucket_requirements == null,
    ])
    error_message = "The module's bucket is private, TLS-only, encrypted with the key, and expires objects after the longer retention; canaries keep successes 7 days and failures 31."
  }
}

run "a_callers_bucket_gets_no_bucket_resources_and_a_contract_instead" {
  command = plan

  variables {
    artifacts = {
      bucket_name   = "shop-observability"
      bucket_region = "eu-west-1"
      prefix        = "canaries/"
      kms_key_arn   = "arn:aws:kms:eu-west-1:111122223333:key/11111111-2222-3333-4444-555555555555"
    }
  }

  assert {
    condition = alltrue([
      length(aws_s3_bucket.artifacts) == 0,
      length(aws_s3_bucket_lifecycle_configuration.artifacts) == 0,
      aws_synthetics_canary.this["home"].artifact_s3_location == "s3://shop-observability/canaries/shop-home",
      output.artifact_bucket_requirements.bucket == "shop-observability",
      contains(output.artifact_bucket_requirements.policy_statements[0].resources, "arn:aws:s3:::shop-observability/canaries/shop-home/*"),
      contains(output.artifact_bucket_requirements.policy_statements[0].principals.AWS, "arn:aws:iam::111122223333:role/shop-home-canary"),
      contains(output.artifact_bucket_requirements.lifecycle.prefixes, "canaries/shop-home/"),
      output.artifact_bucket_requirements.lifecycle.expiration_days == 31,
      jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[5].Condition.StringEquals["kms:ViaService"] == "s3.eu-west-1.amazonaws.com",
    ])
    error_message = "With bucket_name the module creates no bucket and hands the owner the statements, the lifecycle prefixes and the key's Region."
  }
}

run "log_groups_are_the_canary_functions_with_retention_and_the_regions_key" {
  command = plan

  override_resource {
    target          = aws_synthetics_canary.this
    override_during = plan
    values = {
      arn        = "arn:aws:synthetics:eu-west-2:111122223333:canary:shop-home"
      engine_arn = "arn:aws:lambda:eu-west-2:111122223333:function:cwsyn-shop-home-0123abcd-4567-89ef:3"
    }
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_log_group.canary["home"].name == "/aws/lambda/cwsyn-shop-home-0123abcd-4567-89ef",
      aws_cloudwatch_log_group.canary["home"].retention_in_days == 30,
      aws_cloudwatch_log_group.canary["home"].kms_key_id == "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666",
      aws_cloudwatch_log_group.canary["api"].region == "us-east-1",
      aws_cloudwatch_log_group.canary["api"].kms_key_id == "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777",
    ])
    error_message = "Each canary's log group is /aws/lambda/<function> from engine_arn, kept 30 days, under the key for its Region."
  }
}

run "unmanaged_logs_let_lambda_create_the_group" {
  command = plan

  variables {
    logs                = { managed = false }
    acknowledged_checks = ["log_retention_is_bounded"]
  }

  assert {
    condition = alltrue([
      length(aws_cloudwatch_log_group.canary) == 0,
      contains(jsondecode(aws_iam_role_policy.canary["home"].policy).Statement[3].Action, "logs:CreateLogGroup"),
      output.canaries["home"].log_group == null,
      output.governance.logs.retention_days == null,
    ])
    error_message = "managed = false creates no log group and lets the role create its own, which keeps logs forever."
  }
}

run "alarms_notify_the_topic_of_their_severity_on_alarm_and_ok" {
  command = plan

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.success["home"].alarm_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-high"]),
      aws_cloudwatch_metric_alarm.success["home"].ok_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-high"]),
      aws_cloudwatch_metric_alarm.success["shell"].alarm_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-critical"]),
      aws_cloudwatch_metric_alarm.duration["home"].alarm_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-warning"]),
      aws_cloudwatch_metric_alarm.success["home"].tags["Severity"] == "high",
      jsonencode(keys(aws_cloudwatch_metric_alarm.duration)) == jsonencode(["home"]),
    ])
    error_message = "Each alarm goes to its severity's topic, for ALARM and OK; a duration alarm only where duration_alarm_ms is set."
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.success["home"].namespace == "CloudWatchSynthetics",
      aws_cloudwatch_metric_alarm.success["home"].metric_name == "SuccessPercent",
      aws_cloudwatch_metric_alarm.success["home"].dimensions["CanaryName"] == "shop-home",
      aws_cloudwatch_metric_alarm.success["home"].comparison_operator == "LessThanThreshold",
      aws_cloudwatch_metric_alarm.success["home"].threshold == 90,
      aws_cloudwatch_metric_alarm.success["api"].region == "us-east-1",
      aws_cloudwatch_metric_alarm.success["home"].treat_missing_data == "breaching",
      aws_cloudwatch_metric_alarm.success["nightly"].treat_missing_data == "notBreaching",
    ])
    error_message = "Success alarms watch SuccessPercent for the canary in its Region; a silent rate canary breaches, a cron canary does not."
  }
}

run "an_alarm_period_is_never_shorter_than_the_canarys_rate" {
  command = plan

  variables {
    canaries = {
      hourly = { kind = "heartbeat", urls = ["https://www.example.com/"], schedule = "rate(1 hour)" }
      often  = { kind = "heartbeat", urls = ["https://www.example.com/"], schedule = "rate(1 minute)" }
    }
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.success["hourly"].period == 3600,
      aws_cloudwatch_metric_alarm.success["often"].period == 300,
    ])
    error_message = "A period shorter than the rate has no datapoint in most periods: the period is the longer of the two."
  }
}

run "the_group_holds_every_canary" {
  command = plan

  assert {
    condition = alltrue([
      aws_synthetics_group.this[0].name == "shop",
      length(aws_synthetics_group_association.this) == 6,
      aws_synthetics_group_association.this["home"].group_name == "shop",
    ])
    error_message = "One group named after the module, one association per canary."
  }
}

run "key_contracts_are_version_2_and_scoped" {
  command = plan

  assert {
    condition = alltrue([
      length(output.kms_key_policy_requirements) == 3,
      output.kms_key_policy_requirements[0].sid == "SyntheticsArtifacts",
      jsonencode(output.kms_key_policy_requirements[0].principals.services) == jsonencode([]),
      contains(output.kms_key_policy_requirements[0].principals.arns, "arn:aws:iam::111122223333:role/shop-login-canary"),
      jsonencode(output.kms_key_policy_requirements[0].conditions[0].values) == jsonencode(["s3.eu-west-2.amazonaws.com"]),
      jsonencode(output.kms_key_policy_requirements[1].principals.services) == jsonencode(["logs.eu-west-2.amazonaws.com"]),
      jsonencode(output.kms_key_policy_requirements[2].principals.services) == jsonencode(["logs.us-east-1.amazonaws.com"]),
      jsonencode(output.kms_key_policy_requirements[2].conditions[0].values) == jsonencode(["arn:aws:logs:us-east-1:111122223333:log-group:/aws/lambda/cwsyn-shop-api-*"]),
      alltrue([for r in output.kms_key_policy_requirements : length(r.principals.roles) == 0 && length(r.actions) > 0 && r.purpose != ""]),
    ])
    error_message = "One entry for the artifact key (the roles, through S3 only) and one per log key (CloudWatch Logs of that Region, that Region's groups only)."
  }

  assert {
    condition     = alltrue([for r in output.kms_key_policy_requirements : !(length(r.principals.services) > 0 ? anytrue([for c in r.conditions : c.variable == "kms:ViaService"]) : false)])
    error_message = "kms:ViaService never goes on a service-principal entry."
  }
}

run "only_vpc_canaries_get_a_network_contract_and_eni_rights" {
  command = plan

  assert {
    condition = alltrue([
      jsonencode(keys(output.network_contract)) == jsonencode(["internal"]),
      jsonencode(output.network_contract["internal"].interface_endpoints) == jsonencode(["com.amazonaws.eu-west-2.monitoring"]),
      jsonencode(output.network_contract["internal"].gateway_endpoints) == jsonencode(["com.amazonaws.eu-west-2.s3"]),
      jsonencode(output.network_contract["internal"].egress_https_to) == jsonencode(["orders.internal.example.com"]),
      length(aws_synthetics_canary.this["internal"].vpc_config) == 1,
      length(aws_synthetics_canary.this["home"].vpc_config) == 0,
    ])
    error_message = "The VPC canary needs CloudWatch and S3 endpoints and HTTPS to its target; others are outside any VPC."
  }
}

run "the_deployer_may_pass_only_the_canary_roles" {
  command = plan

  assert {
    condition = alltrue([
      jsonencode([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Resource if s.Sid == "PassCanaryRoles"][0]) == jsonencode(sort([for k in ["home", "shell", "api", "internal", "login", "nightly"] : "arn:aws:iam::111122223333:role/shop-${k}-canary"])),
      contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "ManageArtifactBucket"),
      contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "ReadNetwork"),
      !contains([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Sid], "EmptyArtifactBucket"),
    ])
    error_message = "PassRole names the canary roles only; bucket management with a module bucket; network reads with a VPC canary; no object deletion without force_destroy."
  }
}

run "governance_counts_billed_runs" {
  command = plan

  assert {
    condition = alltrue([
      output.governance.canaries["home"].runs_per_month == 8640,
      output.governance.canaries["shell"].runs_per_month == 43200,
      output.governance.canaries["login"].runs_per_month == 5760,
      output.governance.canaries["nightly"].runs_per_month == null,
      output.governance.canaries["nightly"].code == "s3",
      output.governance.canaries["login"].code == "packaged_file",
      output.governance.artifacts.encryption == "SSE_KMS",
      jsonencode(output.governance.logs.customer_keys) == jsonencode(["eu-west-2", "us-east-1"]),
    ])
    error_message = "runs_per_month is 30 days of the rate, doubled by one retry; null for cron."
  }
}

run "tags_carry_the_module_and_the_canarys_own" {
  command = plan

  variables {
    tags = { CostCentre = "cc-1234", Module = "spoofed" }
  }

  assert {
    condition = alltrue([
      aws_synthetics_canary.this["login"].tags["Module"] == "synthetics",
      aws_synthetics_canary.this["login"].tags["Journey"] == "login",
      aws_iam_role.canary["login"].tags["CostCentre"] == "cc-1234",
      aws_s3_bucket.artifacts[0].tags["ManagedBy"] == "Terraform",
    ])
    error_message = "Every billable resource carries the caller's tags, the canary's own, and Module/ManagedBy, which cannot be overridden."
  }
}

run "create_false_plans_nothing" {
  command = plan

  variables {
    create = false
  }

  assert {
    condition = alltrue([
      length(aws_synthetics_canary.this) == 0,
      length(archive_file.code) == 0,
      length(aws_iam_role.canary) == 0,
      length(aws_s3_bucket.artifacts) == 0,
      length(aws_cloudwatch_metric_alarm.success) == 0,
      length(aws_synthetics_group.this) == 0,
    ])
    error_message = "create = false plans no resources."
  }

  assert {
    condition = alltrue([
      output.canaries == null, output.group == null, output.artifact_bucket == null, output.artifact_bucket_requirements == null,
      output.kms_key_policy_requirements == null, output.network_contract == null, output.deployer_requirements == null,
      output.governance == null, output.verify_commands == null,
    ])
    error_message = "create = false leaves every output null."
  }
}
