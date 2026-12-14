# Every input: each kind, a VPC canary, one watching from another Region,
# customer managed keys, every severity, a permissions boundary and the group.

terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = ">= 6.57.1, < 7.0.0" }
    archive = { source = "hashicorp/archive", version = ">= 2.7.1, < 3.0.0" }
  }
}

provider "aws" {
  region = "eu-west-2"
}

variable "alarm_topic_arns" {
  description = "Severity topics (keel-signals' topic_arns)."
  type        = map(string)
  default = {
    info     = "arn:aws:sns:eu-west-2:111122223333:signals-info"
    warning  = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high     = "arn:aws:sns:eu-west-2:111122223333:signals-high"
    critical = "arn:aws:sns:eu-west-2:111122223333:signals-critical"
  }
}

variable "artifacts_key_arn" {
  description = "Customer managed key for the artifact bucket, in eu-west-2."
  type        = string
  default     = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555"
}

variable "log_key_arns" {
  description = "Customer managed keys for the log groups, one per Region a canary runs in."
  type        = map(string)
  default = {
    "eu-west-2" = "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666"
    "us-east-1" = "arn:aws:kms:us-east-1:111122223333:key/33333333-4444-5555-6666-777777777777"
  }
}

variable "login_secret_arn" {
  description = "Secrets Manager secret holding the test user's credentials as JSON { username, password }."
  type        = string
  default     = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:shop/canary-login-AbCdEf"
}

module "synthetics" {
  source = "../.."

  name            = "shop"
  runtime_version = "syn-nodejs-puppeteer-19.0"

  canaries = {
    # Public pages: status and a load-time budget, alarming on slowness too.
    pages = {
      kind                    = "heartbeat"
      urls                    = ["https://www.example.com/", "https://www.example.com/help"]
      max_load_ms             = 5000
      schedule                = "rate(5 minutes)"
      alarm_severity          = "high"
      duration_alarm_ms       = 8000
      duration_alarm_severity = "warning"
    }
    # The shell renders and both remotes serve code.
    shell = {
      kind           = "mfe"
      shell_url      = "https://www.example.com/"
      shell_selector = "#app [data-shell-ready]"
      remote_entries = {
        catalog  = "https://www.example.com/catalog/remoteEntry.js"
        checkout = "https://www.example.com/checkout/mf-manifest.json"
      }
      ignored_console_errors = ["favicon\\.ico"]
      schedule               = "rate(1 minute)"
      alarm_severity         = "critical"
      alarm_success_percent  = 100
    }
    # The public API, watched from us-east-1 as well as served from eu-west-2.
    api = {
      kind = "api"
      requests = {
        health = { url = "https://api.example.com/health", body_contains = "\"status\":\"ok\"" }
        search = {
          url               = "https://api.example.com/search"
          method            = "POST"
          headers           = { "Content-Type" = "application/json" }
          body              = "{\"q\":\"canary\"}"
          expected_statuses = [200, 204]
        }
      }
      region   = "us-east-1"
      schedule = "rate(10 minutes)"
    }
    # An internal service, from inside the VPC.
    internal = {
      kind                   = "heartbeat"
      urls                   = ["https://orders.internal.example.com/healthz"]
      vpc_subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0fedcba9876543210"]
      vpc_security_group_ids = ["sg-0123456789abcdef0"]
      alarm_severity         = "warning"
    }
    # A journey with a secret, from a file in this configuration.
    login = {
      kind            = "script"
      script          = { file = "${path.module}/journey.js" }
      environment     = { LOGIN_URL = "https://www.example.com/login", LOGIN_SECRET_ARN = var.login_secret_arn }
      secret_arns     = [var.login_secret_arn]
      timeout_seconds = 120
      schedule        = "rate(15 minutes)"
      retries         = 1
      active_tracing  = true
      memory_mb       = 1536
      tags            = { Journey = "login" }
    }
    # A Playwright journey another pipeline builds and uploads, run nightly.
    nightly = {
      kind            = "script"
      runtime_version = "syn-nodejs-playwright-9.0"
      script = {
        s3_bucket  = "shop-canary-code-111122223333"
        s3_key     = "nightly/checkout.zip"
        s3_version = "3HL4kqtJlcpXroDTDmJ.rmSpXd3dIbrHY"
        handler    = "checkout.handler"
      }
      schedule        = "cron(0 2 * * ? *)"
      timeout_seconds = 300
      alarm_severity  = "info"
    }
  }

  artifacts = {
    kms_key_arn            = var.artifacts_key_arn
    prefix                 = "canaries/"
    success_retention_days = 7
    failure_retention_days = 60
  }

  logs = {
    retention_days = 90
    kms_key_arns   = var.log_key_arns
  }

  alarm_topic_arns = var.alarm_topic_arns
  alarm_evaluation = { period_seconds = 300, evaluation_periods = 3, datapoints_to_alarm = 2 }

  group                         = true
  role_permissions_boundary_arn = "arn:aws:iam::111122223333:policy/workload-boundary"
  tags                          = { CostCentre = "cc-1234", Service = "shop" }
}

output "canaries" {
  description = "Each canary, its role, artifact location, log group and alarms."
  value       = module.synthetics.canaries
}

output "kms_key_policy_requirements" {
  description = "For the key owners: the canary roles on the artifact key, CloudWatch Logs on the log keys."
  value       = module.synthetics.kms_key_policy_requirements
}

output "network_contract" {
  description = "For the VPC owner: what the internal canary's subnets must reach."
  value       = module.synthetics.network_contract
}

output "deployer_requirements" {
  description = "Attach to the HCP Terraform apply role."
  value       = module.synthetics.deployer_requirements
}

output "governance" {
  description = "The posture, for change review."
  value       = module.synthetics.governance
}
