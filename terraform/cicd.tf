# CI/CD: GitHub -> CodePipeline -> CodeBuild (build/test/scan) -> CodeDeploy (idle environment)
#        -> manual approval -> CodeBuild (switch load balancer traffic)
#
# Pipeline stages:
#   1. Source         GitHub push to the configured branch (via a CodeConnections connection)
#   2. Build          buildspec.yml: secret scan, npm audit, lint, tests, build, package
#   3. DeployToIdle   pipeline/deploy-idle.sh: CodeDeploy to the idle colour + smoke tests on :8080
#   4. Approval       a person reviews the release on the test URL and approves or rejects
#   5. SwitchTraffic  pipeline/switch-traffic.sh: swap listeners so the new release goes live
# Rollback: run the "<name>-rollback" CodeBuild project (swaps traffic back to the previous colour).

locals {
  pipeline_name = "${local.name}-pipeline"
  # CodePipeline stores artifacts under the first 20 characters of the pipeline name.
  pipeline_artifact_prefix = substr(local.pipeline_name, 0, 20)

  # The pipeline-control scripts are kept as normal files in pipeline/ (readable, testable) and
  # embedded into CodeBuild buildspecs here. Each script runs in its own bash process; values it
  # writes to /tmp/outputs.env are then exported as CodePipeline variables.
  script_buildspec = {
    for key, cfg in {
      deploy_idle = { file = "deploy-idle.sh", exported = ["IDLE_COLOR", "APP_VERSION", "TEST_URL", "DEPLOYMENT_ID"] }
      switch      = { file = "switch-traffic.sh", exported = ["LIVE_COLOR", "LIVE_VERSION", "PREVIOUS_COLOR"] }
      } : key => yamlencode({
        version = "0.2"
        env = {
          shell                = "bash"
          "exported-variables" = cfg.exported
        }
        phases = {
          build = {
            commands = [
              "cat > /tmp/run.sh <<'UC03_SCRIPT_EOF'\n${file("${path.module}/../pipeline/${cfg.file}")}\nUC03_SCRIPT_EOF",
              "bash /tmp/run.sh",
              ". /tmp/outputs.env",
            ]
          }
        }
    })
  }

  # Environment variables shared by the deploy/switch/rollback projects.
  traffic_env = {
    LIVE_LISTENER_ARN = aws_lb_listener.live.arn
    TEST_LISTENER_ARN = aws_lb_listener.test.arn
    TG_BLUE_ARN       = aws_lb_target_group.env["blue"].arn
    TG_GREEN_ARN      = aws_lb_target_group.env["green"].arn
    ALB_DNS           = aws_lb.main.dns_name
    TEST_PORT         = tostring(local.test_port)
  }
}

# ---------------- GitHub connection ----------------
# Created in PENDING state. It must be completed ONCE in the AWS console
# (Developer Tools > Settings > Connections > Update pending connection), which installs the
# AWS Connector GitHub App on your repository. No GitHub token is stored anywhere.
resource "aws_codestarconnections_connection" "github" {
  name          = "${local.name}-github"
  provider_type = "GitHub"
}

# ---------------- CodeDeploy ----------------

resource "aws_codedeploy_app" "main" {
  name             = "${local.name}-app"
  compute_platform = "Server"
}

resource "aws_codedeploy_deployment_group" "env" {
  for_each = local.colors

  app_name = aws_codedeploy_app.main.name
  # The deploy scripts read the colour from this name ("...-blue" / "...-green").
  deployment_group_name  = "${local.name}-${each.key}"
  service_role_arn       = aws_iam_role.codedeploy.arn
  deployment_config_name = "CodeDeployDefault.AllAtOnce"
  autoscaling_groups     = [aws_autoscaling_group.env[each.key].name]

  # In-place deployment WITHOUT load balancer control: this group is the idle environment
  # when it is deployed to, so it carries no live traffic. Traffic is switched separately.
  deployment_style {
    deployment_type   = "IN_PLACE"
    deployment_option = "WITHOUT_TRAFFIC_CONTROL"
  }

  # If a deployment fails, CodeDeploy automatically re-installs the last successful release.
  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE"]
  }

  tags = { Color = each.key }
}

# ---------------- CodeBuild ----------------

resource "aws_cloudwatch_log_group" "codebuild" {
  for_each = local.codebuild_roles

  name              = "/aws/codebuild/${local.name}-${each.key}"
  retention_in_days = var.log_retention_days
}

resource "aws_codebuild_project" "build" {
  name          = "${local.name}-build"
  description   = "Secret scan, dependency audit, lint, tests, build and package"
  service_role  = aws_iam_role.codebuild["build"].arn
  build_timeout = 30

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspec.yml"
  }

  artifacts {
    type = "CODEPIPELINE"
  }

  environment {
    type         = "LINUX_CONTAINER"
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = var.codebuild_image
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild["build"].name
    }
  }
}

resource "aws_codebuild_project" "deploy_idle" {
  name          = "${local.name}-deploy-idle"
  description   = "Deploy the release to the idle colour with CodeDeploy, then smoke-test it on the test listener"
  service_role  = aws_iam_role.codebuild["deploy"].arn
  build_timeout = 45

  source {
    type      = "CODEPIPELINE"
    buildspec = local.script_buildspec["deploy_idle"]
  }

  artifacts {
    type = "CODEPIPELINE"
  }

  environment {
    type         = "LINUX_CONTAINER"
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = var.codebuild_image

    dynamic "environment_variable" {
      for_each = merge(local.traffic_env, {
        CODEDEPLOY_APP = aws_codedeploy_app.main.name
        DG_BLUE        = aws_codedeploy_deployment_group.env["blue"].deployment_group_name
        DG_GREEN       = aws_codedeploy_deployment_group.env["green"].deployment_group_name
        RELEASE_BUCKET = aws_s3_bucket.artifacts.bucket
      })
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild["deploy"].name
    }
  }
}

resource "aws_codebuild_project" "switch_traffic" {
  name          = "${local.name}-switch-traffic"
  description   = "After approval: make the tested idle colour live by swapping the ALB listeners"
  service_role  = aws_iam_role.codebuild["switch"].arn
  build_timeout = 10

  source {
    type      = "CODEPIPELINE"
    buildspec = local.script_buildspec["switch"]
  }

  artifacts {
    type = "CODEPIPELINE"
  }

  environment {
    type         = "LINUX_CONTAINER"
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = var.codebuild_image

    dynamic "environment_variable" {
      for_each = merge(local.traffic_env, { MODE = "pipeline" })
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild["switch"].name
    }
  }
}

# Started manually (console "Start build" or AWS CLI) to roll back after a bad release went live.
resource "aws_codebuild_project" "rollback" {
  name          = "${local.name}-rollback"
  description   = "ROLLBACK: swap live traffic back to the previous colour (refuses if it is unhealthy)"
  service_role  = aws_iam_role.codebuild["switch"].arn
  build_timeout = 10

  source {
    type      = "NO_SOURCE"
    buildspec = local.script_buildspec["switch"]
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    type         = "LINUX_CONTAINER"
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = var.codebuild_image

    dynamic "environment_variable" {
      for_each = merge(local.traffic_env, { MODE = "rollback" })
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild["switch"].name
    }
  }
}

# ---------------- CodePipeline ----------------

resource "aws_codepipeline" "main" {
  name          = local.pipeline_name
  role_arn      = aws_iam_role.codepipeline.arn
  pipeline_type = "V2"
  # One release at a time: a new push waits instead of interrupting a release awaiting approval.
  execution_mode = "QUEUED"

  artifact_store {
    location = aws_s3_bucket.artifacts.bucket
    type     = "S3"
  }

  stage {
    name = "Source"
    action {
      name             = "GitHub"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["SourceOutput"]
      configuration = {
        ConnectionArn    = aws_codestarconnections_connection.github.arn
        FullRepositoryId = var.github_repository
        BranchName       = var.github_branch
        # Off while GitHub Actions is the active CI/CD (see github_actions.tf), so a push
        # never starts two deployments at once. The pipeline can still be run manually.
        DetectChanges = tostring(var.codepipeline_auto_trigger)
      }
    }
  }

  stage {
    name = "Build"
    action {
      name             = "BuildTestScanPackage"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      namespace        = "BuildVars"
      input_artifacts  = ["SourceOutput"]
      output_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName = aws_codebuild_project.build.name
      }
    }
  }

  stage {
    name = "DeployToIdle"
    action {
      name            = "DeployAndSmokeTest"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      namespace       = "DeployVars"
      input_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName = aws_codebuild_project.deploy_idle.name
      }
    }
  }

  stage {
    name = "Approval"
    action {
      name     = "ApproveTrafficSwitch"
      category = "Approval"
      owner    = "AWS"
      provider = "Manual"
      version  = "1"
      configuration = merge(
        {
          CustomData = "Release #{DeployVars.APP_VERSION} is running on the IDLE environment (#{DeployVars.IDLE_COLOR}). Test it at ${local.approval_test_url} and approve to make it LIVE."
          # A plain URL (known to Terraform) so pipeline creation never rejects the link field:
          # the HTTPS address of the test (idle) environment when enabled, else the ALB test listener.
          ExternalEntityLink = local.approval_test_url
        },
        var.alarm_email != "" ? { NotificationArn = aws_sns_topic.notifications[0].arn } : {}
      )
    }
  }

  stage {
    name = "SwitchTraffic"
    action {
      name            = "SwapListeners"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      namespace       = "SwitchVars"
      input_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName = aws_codebuild_project.switch_traffic.name
      }
    }
  }
}
