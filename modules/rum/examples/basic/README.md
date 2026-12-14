# basic

The smallest useful call: one app monitor for a shell on `shop.example.com`,
recording 10% of sessions (errors, performance, HTTP), authorised through an
identity pool the module creates for guests only, with the default alarms
(JavaScript errors per page view to `warning`, failed API calls per page view
to `high`, LCP p75 to `warning`).

Hand `web_client_config` to the shell's build (the npm package is the default
delivery) and add `csp_sources.connect_src` to the site's
`Content-Security-Policy`, or the browser blocks the events.
