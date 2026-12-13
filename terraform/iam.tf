# IAM roles. Every service gets its own role with only the permissions it needs.
# Roles hand out short-lived credentials automatically, so NO access keys exist anywhere.

# ======================= EC2 instances =======================

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2" {
  name               = "${local.name}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# SSM Session Manager (shell access without SSH) and CloudWatch agent (logs/metrics).
resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "ec2_cloudwatch" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# The CodeDeploy agent downloads release bundles from the artifacts bucket (read-only, releases/ only).
data "aws_iam_policy_document" "ec2_releases" {
  statement {
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.artifacts.arn}/releases/*"]
  }

  # Listing (releases/ only) turns a missing bundle into a clear "not found" instead of "access denied".
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["releases/*"]
    }
  }
}

resource "aws_iam_role_policy" "ec2_releases" {
  name   = "read-release-bundles"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_releases.json
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${local.name}-ec2-profile"
  role = aws_iam_role.ec2.name
}

# ======================= CodeDeploy service =======================

data "aws_iam_policy_document" "codedeploy_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codedeploy.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "codedeploy" {
  name               = "${local.name}-codedeploy-role"
  assume_role_policy = data.aws_iam_policy_document.codedeploy_assume.json
}

# AWS-managed policy designed for CodeDeploy EC2/Auto Scaling deployments.
resource "aws_iam_role_policy_attachment" "codedeploy" {
  role       = aws_iam_role.codedeploy.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AWSCodeDeployRole"
}

# ======================= CodeBuild projects =======================

data "aws_iam_policy_document" "codebuild_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
  }
}

locals {
  # One role per CodeBuild project, so each can only do its own job.
  codebuild_roles = toset(["build", "deploy", "switch"])
}

resource "aws_iam_role" "codebuild" {
  for_each = local.codebuild_roles

  name               = "${local.name}-cb-${each.key}-role"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume.json
}

# Permissions every CodeBuild project needs: write its own logs, read pipeline artifacts.
data "aws_iam_policy_document" "codebuild_common" {
  for_each = local.codebuild_roles

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.codebuild[each.key].arn}:*"]
  }

  statement {
    sid       = "ReadPipelineArtifacts"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.artifacts.arn}/${local.pipeline_artifact_prefix}/*"]
  }

  statement {
    sid       = "BucketInfo"
    actions   = ["s3:GetBucketLocation", "s3:GetBucketAcl"]
    resources = [aws_s3_bucket.artifacts.arn]
  }

  # --- build: publish the build output and test reports ---
  dynamic "statement" {
    for_each = each.key == "build" ? [1] : []
    content {
      sid       = "WriteBuildOutput"
      actions   = ["s3:PutObject", "s3:PutObjectAcl"]
      resources = ["${aws_s3_bucket.artifacts.arn}/${local.pipeline_artifact_prefix}/*"]
    }
  }

  dynamic "statement" {
    for_each = each.key == "build" ? [1] : []
    content {
      sid = "TestReports"
      actions = [
        "codebuild:CreateReportGroup", "codebuild:CreateReport", "codebuild:UpdateReport",
        "codebuild:BatchPutTestCases", "codebuild:BatchPutCodeCoverages",
      ]
      resources = ["arn:${local.partition}:codebuild:${var.aws_region}:${local.account_id}:report-group/${local.name}-build-*"]
    }
  }

  # --- deploy: upload the release bundle and start a CodeDeploy deployment to the idle group ---
  dynamic "statement" {
    for_each = each.key == "deploy" ? [1] : []
    content {
      sid       = "UploadReleaseBundles"
      actions   = ["s3:PutObject", "s3:GetObject"]
      resources = ["${aws_s3_bucket.artifacts.arn}/releases/*"]
    }
  }

  dynamic "statement" {
    for_each = each.key == "deploy" ? [1] : []
    content {
      sid     = "CodeDeployToEnvironments"
      actions = ["codedeploy:CreateDeployment", "codedeploy:GetDeployment", "codedeploy:GetDeploymentGroup"]
      resources = [
        for color in local.colors :
        "arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:deploymentgroup:${aws_codedeploy_app.main.name}/${aws_codedeploy_deployment_group.env[color].deployment_group_name}"
      ]
    }
  }

  dynamic "statement" {
    for_each = each.key == "deploy" ? [1] : []
    content {
      sid       = "CodeDeployRevisions"
      actions   = ["codedeploy:RegisterApplicationRevision", "codedeploy:GetApplicationRevision"]
      resources = ["arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:application:${aws_codedeploy_app.main.name}"]
    }
  }

  dynamic "statement" {
    for_each = each.key == "deploy" ? [1] : []
    content {
      sid       = "CodeDeployConfig"
      actions   = ["codedeploy:GetDeploymentConfig"]
      resources = ["arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:deploymentconfig:*"]
    }
  }

  # --- deploy + switch: read load balancer state (Describe calls cannot be resource-scoped) ---
  dynamic "statement" {
    for_each = contains(["deploy", "switch"], each.key) ? [1] : []
    content {
      sid = "ReadLoadBalancerState"
      actions = [
        "elasticloadbalancing:DescribeListeners",
        "elasticloadbalancing:DescribeTargetHealth",
        "elasticloadbalancing:DescribeTargetGroups",
      ]
      resources = ["*"]
    }
  }

  # --- switch: change ONLY the two listeners of this load balancer ---
  dynamic "statement" {
    for_each = each.key == "switch" ? [1] : []
    content {
      sid       = "SwapListeners"
      actions   = ["elasticloadbalancing:ModifyListener"]
      resources = [aws_lb_listener.live.arn, aws_lb_listener.test.arn]
    }
  }
}

resource "aws_iam_role_policy" "codebuild" {
  for_each = local.codebuild_roles

  name   = "${each.key}-permissions"
  role   = aws_iam_role.codebuild[each.key].id
  policy = data.aws_iam_policy_document.codebuild_common[each.key].json
}

# ======================= CodePipeline =======================

data "aws_iam_policy_document" "codepipeline_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codepipeline.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "codepipeline" {
  name               = "${local.name}-pipeline-role"
  assume_role_policy = data.aws_iam_policy_document.codepipeline_assume.json
}

data "aws_iam_policy_document" "codepipeline" {
  statement {
    sid       = "ArtifactStore"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:PutObjectAcl"]
    resources = ["${aws_s3_bucket.artifacts.arn}/${local.pipeline_artifact_prefix}/*"]
  }

  statement {
    sid       = "ArtifactBucket"
    actions   = ["s3:GetBucketVersioning", "s3:GetBucketLocation", "s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn]
  }

  statement {
    sid       = "UseGitHubConnection"
    actions   = ["codestar-connections:UseConnection", "codeconnections:UseConnection"]
    resources = [aws_codestarconnections_connection.github.arn]
  }

  statement {
    sid     = "RunCodeBuildProjects"
    actions = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"]
    resources = [
      aws_codebuild_project.build.arn,
      aws_codebuild_project.deploy_idle.arn,
      aws_codebuild_project.switch_traffic.arn,
    ]
  }

  dynamic "statement" {
    for_each = var.alarm_email != "" ? [1] : []
    content {
      sid       = "NotifyApprovers"
      actions   = ["sns:Publish"]
      resources = [aws_sns_topic.notifications[0].arn]
    }
  }
}

resource "aws_iam_role_policy" "codepipeline" {
  name   = "pipeline-permissions"
  role   = aws_iam_role.codepipeline.id
  policy = data.aws_iam_policy_document.codepipeline.json
}
