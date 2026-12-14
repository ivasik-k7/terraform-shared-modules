terraform {
  # 1.9: validations read other variables, and both operands of || and && are evaluated.
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # The per-resource region argument is 6.x; 6.57.1 is the floor the other 6.x modules share.
      version = ">= 6.57.1, < 7.0.0"
    }
  }
}
