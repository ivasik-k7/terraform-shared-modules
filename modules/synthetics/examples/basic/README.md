# Basic

One `heartbeat` canary on a site's home page, every 5 minutes, alarming at
severity `high` to the topic in `alarm_topic_arns` (keel-signals'
`topic_arns`). Artifacts go to a bucket the module creates, with SSE-S3: the
`artifacts_use_a_customer_key` check is acknowledged.

What fails in it: the page answering anything but 200, or not loading within
30 seconds.
