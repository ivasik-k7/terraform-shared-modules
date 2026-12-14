# Guests only: the enhanced flow, so the browser never calls STS itself.
# https://docs.aws.amazon.com/cognito/latest/developerguide/authentication-flow.html
resource "aws_cognito_identity_pool" "this" {
  count = local.create_pool ? 1 : 0

  region                           = local.region
  identity_pool_name               = local.pool_name
  allow_unauthenticated_identities = true
  allow_classic_flow               = false

  tags = local.common_tags
}

# Cognito requires the aud condition; amr limits the role to guest identities.
# https://docs.aws.amazon.com/cognito/latest/developerguide/role-trust-and-permissions.html
resource "aws_iam_role" "guest" {
  count = local.create_pool ? 1 : 0

  name                 = local.role_name
  path                 = var.guest_role.path
  description          = "Browsers of ${var.name} send RUM events (rum:PutRumEvents) to this app monitor only."
  permissions_boundary = var.guest_role.permissions_boundary_arn != "" ? var.guest_role.permissions_boundary_arn : null
  max_session_duration = 3600

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = "cognito-identity.amazonaws.com" }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals             = { "cognito-identity.amazonaws.com:aud" = aws_cognito_identity_pool.this[0].id }
        "ForAnyValue:StringLike" = { "cognito-identity.amazonaws.com:amr" = "unauthenticated" }
      }
    }]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy" "guest" {
  count = local.create_pool ? 1 : 0

  name   = "put-rum-events"
  role   = aws_iam_role.guest[0].id
  policy = local.put_events_policy
}

resource "aws_cognito_identity_pool_roles_attachment" "this" {
  count = local.create_pool ? 1 : 0

  region           = local.region
  identity_pool_id = aws_cognito_identity_pool.this[0].id
  roles            = { unauthenticated = aws_iam_role.guest[0].arn }
}
