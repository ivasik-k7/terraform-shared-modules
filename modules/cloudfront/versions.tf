# release-please rewrites every "v<major>.<minor>.<patch>" string in this file
# on release: write versions here without a leading v.
terraform {
  # 1.9: validations read other variables, and both operands of || and && are
  # evaluated, so conditions use ternaries.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The per-resource region argument (6.0) puts the log delivery, log group
      # and alarms in us-east-1 from any provider Region.
      version = ">= 6.57.1, < 7.0.0"
    }
  }
}
