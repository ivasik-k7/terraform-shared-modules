# Complete

Every input of the module:

| Canary | Kind | Shows |
|---|---|---|
| `pages` | `heartbeat` | Two pages with a 5 s load budget and a duration alarm |
| `shell` | `mfe` | The shell and two remotes (a `remoteEntry.js` and a manifest), every minute, critical |
| `api` | `api` | A GET with a body check and a POST, watched from us-east-1 |
| `internal` | `heartbeat` | An internal service from inside a VPC (`network_contract`) |
| `login` | `script` | [journey.js](journey.js): a sign-in that reads its password from Secrets Manager, with a retry and X-Ray |
| `nightly` | `script` | A Playwright zip another pipeline uploads to S3, run nightly by cron |

Artifacts and log groups use customer managed keys (one log key per Region a
canary runs in); `kms_key_policy_requirements` says what each key's policy
must allow.

What fails in it: any of the checks above, and a canary whose role or key
policy is missing a statement (the run fails to upload its artifacts).
