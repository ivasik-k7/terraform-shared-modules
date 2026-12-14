terraform {
  # 1.9: validations read other variables, and both operands of || and && are
  # evaluated, so conditions use ternaries.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 added the per-resource region argument; 6.57.1 is the repository's 6.x floor.
      # https://github.com/hashicorp/terraform-provider-aws/blob/v6.57.1/website/docs/guides/enhanced-region-support.html.markdown
      version = ">= 6.57.1, < 7.0.0"
    }
  }
}
