# terraform-aws-argocd-slack-app

Terraform module to deploy
[argocd-slack-app](https://github.com/cruxstack/argocd-slack-app) on AWS Lambda.
It posts each Argo CD deploy and incident to Slack as one message, edited in
place as it progresses or recovers.

## Features

- One message per deploy, updated as it syncs, rolls out, and succeeds or fails
- One message per incident, opened after a grace period, closed on recovery
- Blips are dropped and flaps reopen the same message, so channels stay quiet
- Mutes per app, cluster or environment from Slack, each with an expiry
- A weekday digest of apps unhealthy for more than a day
- A setup page creates and installs the Slack app, keeping secrets out of state
- Read-only access to each EKS cluster, with nothing to run in the cluster
- TLS 1.3 with hybrid post-quantum key exchange by default

## Usage

```hcl
module "argocd_slack" {
  source = "github.com/cruxstack/terraform-aws-argocd-slack-app?ref=v0.x.x"

  name = "argocd-slack"

  app_config = {
    channel = "C0123456789"
    setup   = { enabled = true } # first deploy only
    clusters = [
      {
        name       = "prod-use1"
        env        = "prod"
        cluster    = "prod-use1"
        role_arn   = module.cluster_reader_prod.role_arn
        argocd_url = "https://argocd.example.com"
      },
    ]
  }

  cluster_role_arns = [module.cluster_reader_prod.role_arn]
}

# in the cluster's account, with a kubernetes provider for that cluster
module "cluster_reader_prod" {
  source = "github.com/cruxstack/terraform-aws-argocd-slack-app//modules/cluster-reader?ref=v0.x.x"

  cluster_name    = "prod-use1"
  lambda_role_arn = module.argocd_slack.role_arn
}
```

The machine running Terraform needs Docker or another BuildKit endpoint, which
builds the function from source. The region's API Gateway account settings must
name a CloudWatch Logs role, or creating the stage fails. `app_version` must be
argocd-slack-app v0.9.0 or later.

See [`examples/complete`](examples/complete) for more options.

## Inputs

This module also accepts the [`cloudposse/label/null`](https://registry.terraform.io/modules/cloudposse/label/null/latest) context inputs, such as `name`, `tags` and `context`.

| Name | Description | Type | Default | Required |
| --- | --- | --- | --- | --- |
| `app_config` | Configuration of argocd-slack-app, stored as JSON in the SSM parameter `<prefix>ARGOCD_SLACK_CONFIG` that the function reads. See the README for each field. | `object` | n/a | yes |
| `cluster_role_arns` | IAM roles the function may assume to read clusters, such as the `role_arn` outputs of the cluster-reader submodule. Wildcards are allowed. | `list(string)` | `[]` | no |
| `slack_config` | Where the function finds its Slack credentials. Create SecureString parameters `<prefix>SLACK_BOT_TOKEN` and `<prefix>SLACK_SIGNING_SECRET` yourself; the module only lets the function read them. The prefix defaults to `/<id>/`. | `object` | `{}` | no |
| `domain_config` | Custom domain of the REST API: `domain_name`, an ACM `certificate_arn` in this region, and optionally a `route53_zone_id` for its alias record. With a domain, the REST API's own execute-api endpoint is off. | `object` | `{}` | no |
| `api_gateway_config` | TLS of the REST API and its custom domain. `security_policy` defaults to `SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09`, which offers hybrid post-quantum key exchange; `endpoint_access_mode` (`BASIC` or `STRICT`) applies to `SecurityPolicy_*` policies only. | `object` | `{}` | no |
| `app_version` | Git tag, branch, or commit of argocd-slack-app to build. `latest` builds its default branch, which can include breaking changes. | `string` | `"v0.9.1"` | no |
| `poll_schedule` | Schedule that runs a poll: list, then watch, each cluster's Applications. Keep it at one minute; `app_config.watch_seconds` fills the rest. | `object` | `{}` | no |
| `digest_schedule` | Schedule of the daily summary of apps unhealthy for longer than `grace.long_running`. | `object` | `{}` | no |
| `alarm_actions` | Actions, such as SNS topic ARNs, for the error and missing-heartbeat alarms. | `list(string)` | `[]` | no |
| `lambda_config` | Configuration of the Lambda function. A poll runs about `watch_seconds`, so keep the timeout above it. | `object` | `{}` | no |
| `vpc_config` | VPC to run the function in, for private EKS API endpoints. The function needs a route to Slack, STS, EKS, and DynamoDB from these subnets. | `object` | `null` | no |
| `kms_key_arn` | KMS key for the logs, the table, and the Slack parameters. The function may decrypt with it. | `string` | `null` | no |
| `log_retention_days` | Number of days to keep the function's and API Gateway's logs in CloudWatch Logs. | `number` | `30` | no |
| `http_api_enabled` | Keep the HTTP API of earlier versions beside the REST API, so the Slack app's request URLs can move to the REST API's URL before it goes. It never gets the custom domain. | `bool` | `false` | no |

See the [registry](https://registry.terraform.io/modules/cruxstack/argocd-slack-app/aws/latest?tab=inputs)
for every input.

## Outputs

| Name | Description |
| --- | --- |
| `api_endpoint` | Base URL of the REST API that receives Slack's requests: the custom domain's when set, otherwise the stage's invoke URL |
| `domain_alias_target` | `name` and `zone_id` to alias the custom domain to, for a DNS record the module doesn't manage |
| `function_arn` | ARN of the Lambda function |
| `function_name` | Name of the Lambda function |
| `http_api_endpoint` | Base URL of the HTTP API of earlier versions, while http_api_enabled is on |
| `role_arn` | ARN of the function's IAM role; cluster readers trust it |
| `role_name` | Name of the function's IAM role |
| `setup_url` | Installer page that creates and installs the Slack app, while app_config.setup.enabled is on |
| `slack_request_urls` | Request URLs to put in the Slack app's manifest |
| `ssm_parameter_prefix` | SSM path of the Slack credentials (SLACK_BOT_TOKEN, SLACK_SIGNING_SECRET, SLACK_CLIENT_ID, SLACK_CLIENT_SECRET, SLACK_TEAM) |
| `table_name` | Name of the DynamoDB table that keeps deploy, incident, and mute state |

## Setting up

1. Apply this module with `app_config.setup.enabled = true`, then the
   `cluster-reader` submodule for each cluster. The reader's trust policy names
   the function's role, so the role must exist first.
2. Open the `setup_url` output. Paste a Slack app configuration token (from
   [api.slack.com/apps](https://api.slack.com/apps), under "Your App
   Configuration Tokens") and the page creates the app with every URL filled
   in. Or follow its link to create the app yourself from a prefilled manifest
   and paste the credentials back.
3. Click "Install to Slack". The callback saves the bot token. Every credential
   lands in SSM Parameter Store under the prefix (`/<id>/` by default), never in
   Terraform state.
4. Invite the bot to its channels, set `app_config.setup.enabled = false` and
   apply again, which also drops the function's write access to SSM.

Start with `app_config.dry_run = true` to see the messages in the function's
logs, or `app_config.channel_override` to send every cluster to a test channel.

To set the app up by hand instead, create it from the manifest in
[argocd-slack-app](https://github.com/cruxstack/argocd-slack-app#slack-app),
write `SLACK_BOT_TOKEN` and `SLACK_SIGNING_SECRET` under the prefix yourself,
and use the `slack_request_urls` outputs in the manifest.

## Configuration

`app_config` is stored as JSON in the String parameter
`<prefix>ARGOCD_SLACK_CONFIG` (Advanced past 4 KB, 8 KB at most), which the
function reads at startup. Every field except `clusters` is optional; the app's
README describes each one.

| Field | Default | What it does |
| --- | --- | --- |
| `channel` | `""` | Slack channel for clusters that don't set their own |
| `channel_override` | `""` | Sends every cluster to this channel, for testing |
| `dry_run` | `false` | Logs Slack calls instead of making them |
| `timezone` | `"UTC"` | Zone for message times and the digest's date |
| `watch_seconds` | `55` | How long each poll watches for changes; keep it under a minute |
| `rich_blocks` | `true` | Uses the newer Block Kit blocks; the app falls back if Slack refuses them |
| `preview_prefix` | `"preview-"` | Apps with this prefix are flagged for cleanup in the digest when stuck |
| `compact_apps` | `[]` | App name patterns, such as `preview-*`, whose deploys post as one line while they go well |
| `grace` | `5m`, `10m`, `15m`, `10m`, `15m`, `24h`, `72h` | `incident`, `autoscaler`, `flap`, `deploy_window`, `stall`, `long_running`, `preview_cleanup` |
| `owners` | `{}` | App name to Slack user or user group ID, mentioned on prod failures |
| `annotations` | `{}` | Application annotation keys holding `repo`, `commit`, `version`, `actor`, `approved_by`, `pr`, `title`, `run_url`, `changes` |
| `scm` | GitHub URLs | `commit_url`, `pr_url`, `compare_url` and `version_url` (off) templates with `{repo}`, `{commit}`, `{pr}`, `{from}`, `{to}`, `{version}` |
| `links` | `[]` | Buttons on every message, as `text` and `url` templates |
| `setup` | off | The installer: `enabled`, `app_name` (`Argo CD`), `command` (`/argocd`), `base_url` |
| `clusters` | n/a | The Argo CD instances to watch; see below |

Each cluster takes `name` (as people type it in `/argocd mute`), `cluster` (the
EKS cluster name), `role_arn`, `argocd_url`, and optionally `env`, `region`,
`namespace` (default `argocd`), `channel`, `enabled` (default `true`),
`log_lines` (show one redacted error line from a crashed container; needs a
reader with `read_logs`), `links` (instead of the global ones), and `vars`.

A cluster whose Argo CD deploys to other clusters lists them in `destinations`.
Each takes `name`, the `server` its Applications name, and optionally `label`,
`cluster`, `region`, `role_arn` (to read its pods there; list the role in
`cluster_role_arns`), `env`, `log_lines` and `vars`. Messages name the
destination an app runs on, by its `label` if set. Clusters take a `label` too,
and both take `deploy_emoji`: an emoji name, such as `ship`, that ends their
deploy headings.

Link templates can use `{app}`, `{namespace}`, `{cluster}`, `{env}`, `{region}`
and the cluster's `vars`. Put links in `app_config.links` once and keep each
cluster's differences in its `vars`.

## Custom domain and TLS

Set `domain_config` to serve the API on your own host name with an ACM
certificate in the function's region. With `route53_zone_id` the module creates
the alias record; otherwise point your DNS at the `domain_alias_target` output.
A custom domain turns off the REST API's own `execute-api` endpoint, so every
caller uses the domain.

```hcl
domain_config = {
  enabled         = true
  domain_name     = "argocd-slack.example.com"
  certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
  route53_zone_id = "Z0123456789ABCDEFGHIJ"
}
```

The REST API and the domain use `api_gateway_config.security_policy`, by
default `SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09` (TLS 1.3 and 1.2 with forward
secrecy and hybrid post-quantum key exchange), with access mode `BASIC`. See
[security policies for REST APIs](https://docs.aws.amazon.com/apigateway/latest/developerguide/apigateway-security-policies.html).
Without a domain, `api_endpoint` is the stage's invoke URL, which ends in
`/default`.

## Reaching the clusters

The function calls each cluster's Kubernetes API with a token for the reader
role. A cluster with a public endpoint open to the internet needs nothing more.
For a private endpoint, or one limited to some CIDRs, run the function in a VPC
that can reach it with `vpc_config`, and give that VPC a route to Slack, STS,
EKS and DynamoDB.

[`modules/cluster-reader`](modules/cluster-reader) creates, for one EKS
cluster, an IAM role only the function can assume, an EKS access entry, and a
read-only ClusterRole: Applications, pods, events, workloads, jobs, HPAs and
Argo Rollouts, plus pod logs only with `read_logs = true`. No secrets,
ConfigMaps or writes. Apply it with the cluster account's AWS provider and a
Kubernetes provider for the cluster.

## Architecture

```text
+------------------+                         +------------------+
|   EventBridge    |  {"job": "poll"}        |    Slack app     |
|   Scheduler      |  {"job": "digest"}      | buttons, /argocd |
+--------+---------+                         +--------+---------+
         |                                            |
         |                                            | signed requests
         |                                            v
         |                                  +---------+--------+    +---------+
         |                                  |   API Gateway    |    |   SSM   |
         |                                  |   REST API       |    | secrets |
         |                                  +---------+--------+    +----+----+
         |                                            |                  |
         +---------------------+----------------------+                  |
                               |                                         |
                               v                                         |
                    +----------+---------+     +--------------+          |
                    |       Lambda       +---->|   DynamoDB   |          |
                    |  argocd-slack-app  |     |    state     |          |
                    +----+----------+----+     +--------------+          |
                         |          ^                                    |
                         |          +------------------------------------+
            assume role  |
            per cluster  v                       chat.postMessage / update
              +----------+---------+            +-------------------------+
              |  EKS API (read)    |            |        Slack API        |
              |  Argo CD apps,     |            +-------------------------+
              |  pods, events      |
              +--------------------+
```

## Upgrading

### From the HTTP API to the REST API

Earlier versions served Slack through an API Gateway HTTP API, which only
offers the `TLS_1_2` policy. This version replaces it with a REST API at a new
URL. To move without dropping Slack's requests:

1. Set `app_version` to argocd-slack-app v0.9.0 or later, which reads its
   config from SSM and accepts REST API events, and apply with
   `http_api_enabled = true`. The HTTP API keeps its resources and URL
   (`http_api_endpoint`) beside the new REST API.
2. Point the Slack app at the new URLs from the `slack_request_urls` outputs:
   the request URLs under "Interactivity & Shortcuts", "Slash Commands" and
   "Event Subscriptions" (Slack verifies this one when you save it), and the
   redirect URL under "OAuth & Permissions"
   (`<api_endpoint>/slack/oauth/callback`), which a reinstall needs.
3. Once the HTTP API's access logs show no more requests, set
   `http_api_enabled = false` and apply to remove it.

## License

Apache-2.0. See [LICENSE](LICENSE).
