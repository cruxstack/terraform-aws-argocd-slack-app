# Runs the module with mocked providers, so these tests need no AWS account
# and build nothing. Run with: terraform test

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }
  mock_data "aws_eks_cluster" {
    defaults = {
      arn = "arn:aws:eks:us-east-1:111122223333:cluster/prod-use1"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::111122223333:role/test"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:111122223333:log-group:mock"
    }
  }
  mock_resource "aws_dynamodb_table" {
    defaults = {
      arn = "arn:aws:dynamodb:us-east-1:111122223333:table/test"
    }
  }
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:us-east-1:111122223333:abc123"
    }
  }
  mock_resource "aws_api_gateway_stage" {
    defaults = {
      invoke_url = "https://abc123.execute-api.us-east-1.amazonaws.com/default"
    }
  }
  mock_resource "aws_api_gateway_domain_name" {
    defaults = {
      regional_domain_name = "d-abc123.execute-api.us-east-1.amazonaws.com"
      regional_zone_id     = "Z1UJRXOUMOOFQ8"
    }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      api_endpoint  = "https://old123.execute-api.us-east-1.amazonaws.com"
      execution_arn = "arn:aws:execute-api:us-east-1:111122223333:old123"
    }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-1:111122223333:function:test"
      invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/functions/test/invocations"
    }
  }
}

mock_provider "buildkit" {}

variables {
  name = "test"
  app_config = {
    channel = "C0123456789"
    clusters = [
      { name = "prod-use1", cluster = "prod-use1", env = "prod", role_arn = "arn:aws:iam::111122223333:role/prod-use1-argocd-slack" },
    ]
  }
}

run "defaults" {
  assert {
    condition = alltrue([
      aws_lambda_function.this[0].runtime == "provided.al2023",
      aws_lambda_function.this[0].handler == "bootstrap",
      aws_lambda_function.this[0].architectures[0] == "arm64",
      aws_lambda_function.this[0].timeout == 75,
      aws_lambda_function.this[0].source_code_hash == buildkit_artifact.app[0].artifact_sha256,
    ])
    error_message = "the function should run the arm64 go binary and redeploy when the artifact changes"
  }

  assert {
    condition = alltrue([
      buildkit_artifact.app[0].build_args.APP_VERSION == "v0.9.0",
      buildkit_artifact.app[0].build_args.APP_REPO == "https://github.com/cruxstack/argocd-slack-app.git",
      buildkit_artifact.app[0].build_args.GOARCH == "arm64",
      buildkit_artifact.app[0].artifact_dst_path == "./dist/test/package.zip",
    ])
    error_message = "the artifact should be built at the pinned version for arm64, at a path unique to the instance"
  }

  assert {
    condition = alltrue([
      toset(keys(aws_lambda_function.this[0].environment[0].variables)) == toset(["LOG_LEVEL", "SLACK_BOT_TOKEN", "SLACK_SIGNING_SECRET", "SLACK_CLIENT_ID", "SLACK_CLIENT_SECRET", "SLACK_TEAM", "SSM_KMS_KEY_ID", "TABLE_NAME", "ARGOCD_SLACK_CONFIG_PARAMETER", "ARGOCD_SLACK_CONFIG_SHA256"]),
      aws_lambda_function.this[0].environment[0].variables.ARGOCD_SLACK_CONFIG_PARAMETER == "arn:aws:ssm:us-east-1:111122223333:parameter/test/ARGOCD_SLACK_CONFIG",
      aws_lambda_function.this[0].environment[0].variables.ARGOCD_SLACK_CONFIG_SHA256 == sha256(aws_ssm_parameter.config[0].value),
      aws_lambda_function.this[0].environment[0].variables.SLACK_BOT_TOKEN == "arn:aws:ssm:us-east-1:111122223333:parameter/test/SLACK_BOT_TOKEN",
      aws_lambda_function.this[0].environment[0].variables.SLACK_SIGNING_SECRET == "arn:aws:ssm:us-east-1:111122223333:parameter/test/SLACK_SIGNING_SECRET",
      aws_lambda_function.this[0].environment[0].variables.TABLE_NAME == "test",
      aws_lambda_function.this[0].environment[0].variables.LOG_LEVEL == "info",
    ])
    error_message = "the function should get exactly its variables, with the slack secrets and config as parameter arns"
  }

  assert {
    condition = alltrue([
      jsondecode(aws_ssm_parameter.config[0].value).channel == "C0123456789",
      jsondecode(aws_ssm_parameter.config[0].value).timezone == "UTC",
      jsondecode(aws_ssm_parameter.config[0].value).grace.incident == "5m",
      jsondecode(aws_ssm_parameter.config[0].value).scm.commit_url == "https://github.com/{repo}/commit/{commit}",
      jsondecode(aws_ssm_parameter.config[0].value).scm.compare_url == "https://github.com/{repo}/compare/{from}...{to}",
      jsondecode(aws_ssm_parameter.config[0].value).annotations.changes == "",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].namespace == "argocd",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].enabled == true,
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].log_lines == false,
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations == [],
      aws_ssm_parameter.config[0].name == "/test/ARGOCD_SLACK_CONFIG",
      aws_ssm_parameter.config[0].type == "String",
      aws_ssm_parameter.config[0].tier == "Standard",
    ])
    error_message = "the config should reach the function's parameter as json with its defaults filled in"
  }

  assert {
    condition = alltrue([
      toset(flatten([
        for path, ops in jsondecode(aws_api_gateway_rest_api.this[0].body).paths : [for method, op in ops : "${upper(method)} ${path}"]
      ])) == toset(["POST /slack/interactivity", "POST /slack/commands", "POST /slack/events", "GET /healthz", "GET /setup", "POST /setup", "GET /slack/oauth/install", "GET /slack/oauth/callback"]),
      alltrue(flatten([
        for path, ops in jsondecode(aws_api_gateway_rest_api.this[0].body).paths : [
          for method, op in ops : op == {
            "x-amazon-apigateway-integration" = {
              type                 = "aws_proxy"
              httpMethod           = "POST"
              uri                  = "arn:aws:apigateway:us-east-1:lambda:path/functions/test/invocations"
              payloadFormatVersion = "1.0"
            }
          }
        ]
      ])),
      jsondecode(aws_api_gateway_rest_api.this[0].body).openapi == "3.0.1",
      aws_api_gateway_deployment.this[0].triggers.redeployment == sha1(aws_api_gateway_rest_api.this[0].body),
      aws_api_gateway_stage.this[0].stage_name == "default",
      aws_lambda_permission.rest_api[0].source_arn == "arn:aws:execute-api:us-east-1:111122223333:abc123/*",
      output.api_endpoint == "https://abc123.execute-api.us-east-1.amazonaws.com/default",
      output.slack_request_urls.commands == "https://abc123.execute-api.us-east-1.amazonaws.com/default/slack/commands",
      output.slack_request_urls.interactivity == "https://abc123.execute-api.us-east-1.amazonaws.com/default/slack/interactivity",
      output.slack_request_urls.events == "https://abc123.execute-api.us-east-1.amazonaws.com/default/slack/events",
    ])
    error_message = "slack's request urls, the installer and the health check should be routed to the function through the rest api's default stage"
  }

  assert {
    condition = alltrue([
      aws_api_gateway_rest_api.this[0].endpoint_configuration[0].types[0] == "REGIONAL",
      length(aws_api_gateway_rest_api.this[0].binary_media_types) == 1,
      aws_api_gateway_rest_api.this[0].binary_media_types[0] == "*/*",
      aws_api_gateway_rest_api.this[0].security_policy == "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09",
      aws_api_gateway_rest_api.this[0].endpoint_access_mode == "BASIC",
      aws_api_gateway_rest_api.this[0].disable_execute_api_endpoint == false,
      aws_api_gateway_method_settings.this[0].method_path == "*/*",
      aws_api_gateway_method_settings.this[0].settings[0].metrics_enabled == false,
      aws_api_gateway_method_settings.this[0].settings[0].logging_level == "OFF",
      aws_api_gateway_method_settings.this[0].settings[0].throttling_burst_limit == -1,
      aws_api_gateway_method_settings.this[0].settings[0].throttling_rate_limit == -1,
      toset(keys(jsondecode(aws_api_gateway_stage.this[0].access_log_settings[0].format))) == toset(["requestId", "ip", "requestTime", "httpMethod", "path", "routeKey", "status", "protocol", "responseLength", "integrationStatus", "integrationError"]),
      jsondecode(aws_api_gateway_stage.this[0].access_log_settings[0].format).integrationError == "$context.integration.error",
    ])
    error_message = "the rest api should be regional with the post-quantum tls policy, take every body as binary, and log as the http api did"
  }

  assert {
    condition = alltrue([
      length(aws_apigatewayv2_api.this) == 0,
      length(aws_apigatewayv2_stage.this) == 0,
      length(aws_apigatewayv2_integration.this) == 0,
      length(aws_apigatewayv2_route.this) == 0,
      length(aws_lambda_permission.api_gateway) == 0,
      length(aws_api_gateway_domain_name.this) == 0,
      length(aws_api_gateway_base_path_mapping.this) == 0,
      length(aws_route53_record.this) == 0,
      output.http_api_endpoint == null,
      output.domain_alias_target == null,
    ])
    error_message = "by default there should be no http api and no custom domain"
  }

  assert {
    condition = alltrue([
      aws_scheduler_schedule.this["poll"].schedule_expression == "rate(1 minute)",
      aws_scheduler_schedule.this["poll"].target[0].input == jsonencode({ job = "poll" }),
      aws_scheduler_schedule.this["digest"].schedule_expression == "cron(30 9 ? * MON-FRI *)",
      aws_scheduler_schedule.this["digest"].schedule_expression_timezone == "UTC",
      aws_scheduler_schedule.this["digest"].target[0].input == jsonencode({ job = "digest" }),
    ])
    error_message = "the schedules should invoke the function with the poll and digest jobs"
  }

  assert {
    condition = alltrue([
      aws_dynamodb_table.this[0].hash_key == "pk",
      aws_dynamodb_table.this[0].range_key == "sk",
      aws_dynamodb_table.this[0].ttl[0].attribute_name == "ttl",
      aws_dynamodb_table.this[0].point_in_time_recovery[0].enabled,
      aws_dynamodb_table.this[0].deletion_protection_enabled,
      aws_lambda_function_event_invoke_config.this[0].maximum_retry_attempts == 0,
    ])
    error_message = "state should live in a protected, recoverable table, and async jobs should not retry"
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.this[0].statement :
      s.sid == "ReadSlackCredentials" && toset(s.resources) == toset(["arn:aws:ssm:us-east-1:111122223333:parameter/test/*"])
    ])
    error_message = "the function should read parameters under its prefix only"
  }

  assert {
    condition = alltrue([
      !anytrue([for s in data.aws_iam_policy_document.this[0].statement : s.sid == "AssumeClusterReaders"]),
      !anytrue([for s in data.aws_iam_policy_document.this[0].statement : s.sid == "UseKey"]),
      anytrue([
        for s in data.aws_iam_policy_document.this[0].statement :
        s.sid == "PublishHeartbeat" && contains(flatten([for c in s.condition : c.values]), "ArgoCDSlack")
      ]),
    ])
    error_message = "without cluster roles or a key, the policy should not grant them, and metrics should be limited to the heartbeat namespace"
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.heartbeat[0].namespace == "ArgoCDSlack",
      aws_cloudwatch_metric_alarm.heartbeat[0].metric_name == "PollSucceeded",
      aws_cloudwatch_metric_alarm.heartbeat[0].treat_missing_data == "breaching",
      aws_cloudwatch_metric_alarm.heartbeat[0].dimensions == null,
      length(aws_security_group.this) == 0,
      output.ssm_parameter_prefix == "/test/",
      output.setup_url == null,
      !anytrue([for st in data.aws_iam_policy_document.this[0].statement : st.sid == "SaveSlackCredentials"]),
    ])
    error_message = "a missing heartbeat should alarm, and nothing vpc-related should exist without vpc_config"
  }
}

run "cluster_roles_vpc_key_and_prefix" {
  variables {
    cluster_role_arns = ["arn:aws:iam::111122223333:role/*-argocd-slack"]
    slack_config      = { ssm_parameter_prefix = "/ops/argocd-slack/" }
    kms_key_arn       = "arn:aws:kms:us-east-1:111122223333:key/0123"
    lambda_config     = { architecture = "x86_64", log_level = "debug" }
    vpc_config = {
      vpc_id     = "vpc-0123456789abcdef0"
      subnet_ids = ["subnet-0123456789abcdef0"]
    }
  }

  assert {
    condition = alltrue([
      anytrue([
        for s in data.aws_iam_policy_document.this[0].statement :
        s.sid == "AssumeClusterReaders" && s.resources == toset(["arn:aws:iam::111122223333:role/*-argocd-slack"])
      ]),
      anytrue([
        for s in data.aws_iam_policy_document.this[0].statement :
        s.sid == "ReadSlackCredentials" && s.resources == toset(["arn:aws:ssm:us-east-1:111122223333:parameter/ops/argocd-slack/*"])
      ]),
      anytrue([for s in data.aws_iam_policy_document.this[0].statement : s.sid == "UseKey"]),
    ])
    error_message = "the function should assume the cluster roles, read the custom prefix, and use the key"
  }

  assert {
    condition = alltrue([
      aws_lambda_function.this[0].environment[0].variables.SLACK_BOT_TOKEN == "arn:aws:ssm:us-east-1:111122223333:parameter/ops/argocd-slack/SLACK_BOT_TOKEN",
      aws_lambda_function.this[0].environment[0].variables.LOG_LEVEL == "debug",
      buildkit_artifact.app[0].build_args.GOARCH == "amd64",
      length(aws_security_group.this) == 1,
      length(aws_iam_role_policy_attachment.vpc) == 1,
      aws_dynamodb_table.this[0].server_side_encryption[0].kms_key_arn == "arn:aws:kms:us-east-1:111122223333:key/0123",
    ])
    error_message = "the prefix, log level, architecture, vpc, and key should all apply"
  }
}

run "setup_on" {
  variables {
    app_config = {
      channel = "C0123456789"
      setup   = { enabled = true }
      clusters = [
        { name = "prod-use1", cluster = "prod-use1" },
      ]
    }
  }

  assert {
    condition = alltrue([
      anytrue([
        for st in data.aws_iam_policy_document.this[0].statement :
        st.sid == "SaveSlackCredentials" && contains(st.actions, "ssm:PutParameter") && toset(st.resources) == toset(["arn:aws:ssm:us-east-1:111122223333:parameter/test/*"])
      ]),
      output.setup_url == "${aws_api_gateway_stage.this[0].invoke_url}/setup",
      jsondecode(aws_ssm_parameter.config[0].value).setup.enabled == true,
    ])
    error_message = "with setup on, the function may write its slack credentials and the setup url is output"
  }
}

run "schedules_off" {
  variables {
    poll_schedule   = { enabled = false }
    digest_schedule = { enabled = false }
  }

  assert {
    condition = alltrue([
      length(aws_scheduler_schedule.this) == 0,
      length(aws_iam_role.scheduler) == 0,
      length(aws_cloudwatch_metric_alarm.heartbeat) == 0,
    ])
    error_message = "without schedules there should be no scheduler role and no heartbeat alarm"
  }
}

run "custom_domain_with_http_api_kept" {
  variables {
    http_api_enabled = true
    domain_config = {
      enabled         = true
      domain_name     = "argocd-slack.example.com"
      certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/0123"
      route53_zone_id = "Z0123456789ABCDEFGHIJ"
    }
  }

  assert {
    condition = alltrue([
      aws_api_gateway_domain_name.this[0].domain_name == "argocd-slack.example.com",
      aws_api_gateway_domain_name.this[0].regional_certificate_arn == "arn:aws:acm:us-east-1:111122223333:certificate/0123",
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].types[0] == "REGIONAL",
      aws_api_gateway_domain_name.this[0].security_policy == "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09",
      aws_api_gateway_domain_name.this[0].endpoint_access_mode == "BASIC",
      aws_api_gateway_base_path_mapping.this[0].api_id == "abc123",
      aws_api_gateway_base_path_mapping.this[0].stage_name == "default",
      aws_api_gateway_base_path_mapping.this[0].domain_name == "argocd-slack.example.com",
      aws_route53_record.this[0].zone_id == "Z0123456789ABCDEFGHIJ",
      aws_route53_record.this[0].type == "A",
      one(aws_route53_record.this[0].alias).name == "d-abc123.execute-api.us-east-1.amazonaws.com",
      one(aws_route53_record.this[0].alias).zone_id == "Z1UJRXOUMOOFQ8",
      aws_api_gateway_rest_api.this[0].disable_execute_api_endpoint == true,
      output.api_endpoint == "https://argocd-slack.example.com",
      output.slack_request_urls.events == "https://argocd-slack.example.com/slack/events",
      output.domain_alias_target == { name = "d-abc123.execute-api.us-east-1.amazonaws.com", zone_id = "Z1UJRXOUMOOFQ8" },
    ])
    error_message = "the custom domain should map to the rest api's stage with the post-quantum policy and an alias record"
  }

  assert {
    condition = alltrue([
      toset(keys(aws_apigatewayv2_route.this)) == toset(["POST /slack/interactivity", "POST /slack/commands", "POST /slack/events", "GET /healthz", "GET /setup", "POST /setup", "GET /slack/oauth/install", "GET /slack/oauth/callback"]),
      aws_apigatewayv2_stage.this[0].name == "$default",
      aws_apigatewayv2_integration.this[0].payload_format_version == "2.0",
      aws_lambda_permission.api_gateway[0].statement_id == "AllowExecutionFromAPIGateway",
      aws_lambda_permission.api_gateway[0].source_arn == "arn:aws:execute-api:us-east-1:111122223333:old123/*/*",
      aws_lambda_permission.rest_api[0].statement_id == "AllowExecutionFromRestAPI",
      output.http_api_endpoint == "https://old123.execute-api.us-east-1.amazonaws.com",
    ])
    error_message = "with http_api_enabled the previous http api should stay as it was, beside the rest api and without the domain"
  }
}

run "custom_domain_without_zone" {
  variables {
    domain_config = {
      enabled         = true
      domain_name     = "argocd-slack.example.com"
      certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/0123"
    }
  }

  assert {
    condition = alltrue([
      length(aws_api_gateway_domain_name.this) == 1,
      length(aws_route53_record.this) == 0,
      output.domain_alias_target.name == "d-abc123.execute-api.us-east-1.amazonaws.com",
    ])
    error_message = "without a zone the module should leave the dns record to the caller and output its target"
  }
}

run "legacy_tls_policy" {
  variables {
    api_gateway_config = { security_policy = "TLS_1_2" }
  }

  assert {
    condition = alltrue([
      aws_api_gateway_rest_api.this[0].security_policy == "TLS_1_2",
      local.endpoint_access_mode == null,
    ])
    error_message = "a legacy policy should apply without an endpoint access mode"
  }
}

run "disabled" {
  variables {
    enabled = false
  }

  assert {
    condition = alltrue([
      length(aws_lambda_function.this) == 0,
      length(buildkit_artifact.app) == 0,
      length(aws_dynamodb_table.this) == 0,
      length(aws_api_gateway_rest_api.this) == 0,
      length(aws_api_gateway_stage.this) == 0,
      length(aws_apigatewayv2_api.this) == 0,
      length(aws_scheduler_schedule.this) == 0,
      output.api_endpoint == null,
      output.slack_request_urls == null,
    ])
    error_message = "a disabled module should create nothing"
  }
}

# -------------------------------------------------------------- validation ---

run "destinations" {
  variables {
    app_config = {
      channel      = "C0123456789"
      compact_apps = ["preview-*"]
      clusters = [{
        name = "argocd-t1", cluster = "tools", region = "us-east-2", namespace = "argocd-t1", deploy_icon = "https://icons.example/prod.png"
        destinations = [
          { name = "tools", server = "https://kubernetes.default.svc" },
          { name = "tao-prod-use1", label = "tao in use1-prod", server = "https://abc.gr7.us-east-1.eks.amazonaws.com", cluster = "tao", region = "us-east-1", role_arn = "arn:aws:iam::444455556666:role/tao-argocd-slack", env = "prod", log_lines = true, vars = { telemetry_cluster = "common-tao" } },
        ]
      }]
    }
  }

  assert {
    condition = alltrue([
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[0].name == "tools",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[0].log_lines == null,
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[0].region == "",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[1].cluster == "tao",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[1].label == "tao in use1-prod",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[0].label == "",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].deploy_icon == "https://icons.example/prod.png",
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[0].deploy_icon == "",
      jsondecode(aws_ssm_parameter.config[0].value).compact_apps == ["preview-*"],
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[1].log_lines == true,
      jsondecode(aws_ssm_parameter.config[0].value).clusters[0].destinations[1].vars.telemetry_cluster == "common-tao",
    ])
    error_message = "destinations should pass through, leaving unset log_lines and region for the app to inherit"
  }
}

run "large_config_uses_an_advanced_parameter" {
  variables {
    app_config = {
      channel = "C0123456789"
      clusters = [
        for i in range(15) : {
          name       = "cluster-${i}"
          cluster    = "cluster-${i}"
          argocd_url = "https://argocd-${i}.example.com"
          links = [
            { text = "Logs", url = "https://logs.example.com/search?cluster=cluster-${i}&namespace={namespace}" },
          ]
        }
      ]
    }
  }

  assert {
    condition     = length(aws_ssm_parameter.config[0].value) > 4096 && aws_ssm_parameter.config[0].tier == "Advanced"
    error_message = "a config past 4 KB needs an advanced parameter"
  }
}

run "rejects_config_over_the_parameter_limit" {
  command = plan

  variables {
    app_config = {
      channel = "C0123456789"
      clusters = [
        for i in range(60) : {
          name       = "cluster-${i}"
          cluster    = "cluster-${i}"
          argocd_url = "https://argocd-${i}.example.com"
          links = [
            { text = "Logs", url = "https://logs.example.com/search?cluster=cluster-${i}&namespace={namespace}" },
          ]
        }
      ]
    }
  }

  expect_failures = [aws_lambda_function.this]
}

run "rejects_duplicate_cluster_names" {
  command = plan

  variables {
    app_config = {
      channel = "C0123456789"
      clusters = [
        { name = "prod-use1", cluster = "a" },
        { name = "prod-use1", cluster = "b" },
      ]
    }
  }

  expect_failures = [var.app_config]
}

run "rejects_destination_named_like_a_cluster" {
  command = plan

  variables {
    app_config = {
      channel = "C0123456789"
      clusters = [
        { name = "prod-use1", cluster = "a", destinations = [{ name = "dev-use1" }] },
        { name = "dev-use1", cluster = "b" },
      ]
    }
  }

  expect_failures = [var.app_config]
}

run "rejects_cluster_without_channel" {
  command = plan

  variables {
    app_config = {
      clusters = [{ name = "prod-use1", cluster = "a" }]
    }
  }

  expect_failures = [var.app_config]
}

run "rejects_timeout_shorter_than_a_poll" {
  command = plan

  variables {
    lambda_config = { timeout = 60 }
  }

  expect_failures = [aws_lambda_function.this]
}

run "rejects_domain_without_certificate" {
  command = plan

  variables {
    domain_config = { enabled = true, domain_name = "argocd-slack.example.com" }
  }

  expect_failures = [var.domain_config]
}

run "rejects_unknown_endpoint_access_mode" {
  command = plan

  variables {
    api_gateway_config = { endpoint_access_mode = "LOOSE" }
  }

  expect_failures = [var.api_gateway_config]
}

run "rejects_unknown_security_policy" {
  command = plan

  variables {
    api_gateway_config = { security_policy = "TLS_1_3" }
  }

  expect_failures = [var.api_gateway_config]
}
