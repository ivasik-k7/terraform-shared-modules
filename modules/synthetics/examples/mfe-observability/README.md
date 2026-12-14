# Micro-frontend observability

Canaries for a site served by [`modules/cloudfront`](../../../cloudfront)
with release routing:

- `shell` (`mfe`, every minute, critical): the shell renders `#root` without
  console errors or failed requests, and the catalog remote's
  `remoteEntry.js` and `mf-manifest.json` come back as code through the CDN,
  at the unversioned URLs the release router serves.
- `routes` (`heartbeat`): client-side routes return the shell's page, not a
  403 or 404.

Set `site_origin` to the custom domain once it has one; until then the
canaries use the distribution's `*.cloudfront.net` name.

What fails in it: a release whose entry is missing or served as HTML, a
remote that throws inside the shell, a route the router no longer rewrites.
