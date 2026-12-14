terraform {
  # 1.9: validations read other variables, and both operands of || and && are
  # evaluated, so conditions use ternaries.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The per-resource region argument (6.0) lets a canary watch from another Region.
      version = ">= 6.57.1, < 7.0.0"
    }
    archive = {
      source = "hashicorp/archive"
      # The archive_file resource with source blocks builds the zip during the apply.
      version = ">= 2.7.1, < 3.0.0"
    }
  }
}
