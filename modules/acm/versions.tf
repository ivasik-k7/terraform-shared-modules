terraform {
  # 1.9: validations read other variables, and both operands of || and && are
  # evaluated, so conditions use ternaries.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 added the per-resource region argument the certificates use. 6.57.1
      # is the floor of the repository's other 6.x modules, so they share a workspace.
      version = ">= 6.57.1, < 7.0.0"
    }
  }
}
