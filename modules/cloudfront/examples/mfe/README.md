# mfe

A shell application and two remote micro-frontends (`catalog`, `checkout`)
behind one domain, composed from the sibling modules:

| Module | Gives |
|---|---|
| [`../../../acm`](../../../acm) | The viewer certificate in us-east-1, validated in the zone; `certificates["site"].arn` waits until it is issued |
| [`../../../wafv2`](../../../wafv2) | A CLOUDFRONT-scope web ACL: `web_acl_arn` |
| [`../../../s3`](../../../s3) | The private frontends bucket; `cloudfront_distribution_arns` writes the origin access control statement |
| [`../..`](../..) | The distribution, the router function and the release key value store |
| [`../../../route53`](../../../route53) | The A and AAAA alias records from `alias_records` |
| [`../../../keel-signals`](../../../keel-signals) | INFO, WARNING, HIGH and CRITICAL topics: `topic_arns`, where the alarms below report |
| [`../../../rum`](../../../rum) | Real-user monitoring of the shell; its `csp_sources` go into the distribution's Content-Security-Policy, `web_client_config` into the shell's build |
| [`../../../synthetics`](../../../synthetics) | A canary every 5 minutes that renders the shell and fetches each remote entry, CRITICAL when it fails |

The bucket name is a local value used by both the bucket and the
distribution, so the bucket policy can name the distribution without a
dependency cycle.

## Layout and release flow

```
s3://shop-frontends-111122223333/
  shell/v7/index.html, shell/v7/assets/app.3f9c.js
  catalog/v12/remoteEntry.js, catalog/v12/mf-manifest.json, catalog/v12/chunk.81a2.js
  checkout/v4/remoteEntry.js, ...
```

Each micro-frontend is built with its versioned public path
(`/catalog/v12/`), so every chunk URL is unique and cacheable for a year. Only
the stable entry points are resolved at the edge:

| Viewer asks for | Router serves |
|---|---|
| `/orders/42` (any extensionless path) | `/v7/index.html` from the `shell` origin path, so `shell/v7/index.html` |
| `/catalog/remoteEntry.js` | `/catalog/v12/remoteEntry.js` |
| `/catalog/v12/chunk.81a2.js` | unchanged |
| `/catalog/v12/missing.js` | unchanged: 403 from S3, not the shell's HTML |

A pipeline (with `output.pipelines["catalog"].iam_policy`) releases like this:

```bash
aws s3 sync dist/ s3://shop-frontends-111122223333/catalog/v13/ \
  --cache-control "public, max-age=31536000, immutable" --exclude remoteEntry.js --exclude mf-manifest.json
aws s3 cp dist/remoteEntry.js s3://shop-frontends-111122223333/catalog/v13/remoteEntry.js --cache-control "no-cache"
aws s3 cp dist/mf-manifest.json s3://shop-frontends-111122223333/catalog/v13/mf-manifest.json --cache-control "no-cache"

kvs=<output.pipelines["catalog"].key_value_store_arn>
etag=$(aws cloudfront-keyvaluestore describe-key-value-store --kvs-arn "$kvs" --query ETag --output text)
aws cloudfront-keyvaluestore update-keys --kvs-arn "$kvs" --if-match "$etag" --puts Key=catalog,Value=v13
```

Rollback is the same `update-keys` with the previous version. No invalidation
and no distribution deployment is involved; the old version's files stay
where they are until a lifecycle rule or the pipeline removes them.

## Status

The sibling modules are being rewritten alongside this one; this example is
written to the contract between them (`certificates`, `web_acl_arn`,
`cloudfront_distribution_arns`, `records`). It is not part of this module's
`terraform test` suite until all four have landed.
