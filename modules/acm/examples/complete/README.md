# complete

Every input of the module in one call, with five certificates:

| Key | Shows |
|---|---|
| `cdn` | A CloudFront certificate (us-east-1 from a eu-west-2 provider), ECDSA P-256, wildcard and apex: one validation record for both |
| `api` | A regional certificate (eu-west-2) that also names `example.com`: it reuses `cdn`'s record rather than writing a second one |
| `app` | A certificate in eu-west-1 whose names are validated in the delegated `app.example.com` zone, the longest matching suffix |
| `partner` | An exportable certificate; the `private_keys_stay_in_aws` warning is acknowledged and listed in `output.governance` |
| `internal` | A private certificate from AWS Private CA: no validation, and `output.deployer_requirements.private_ca` says what the CA owner grants |

Inputs: `zone_id` and `app_zone_id` (public hosted zones in this account),
and `private_ca_arn` (a CA in eu-west-2 that ACM may issue from).

Attach `deployer_requirements.iam_policy` to the role that applies it, and
run `verify_commands` from CloudShell after the apply.
