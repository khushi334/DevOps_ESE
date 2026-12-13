# GitHub Actions CI/CD (.github/workflows/cicd.yml and rollback.yml).
#
# Why: this account's CodeBuild concurrency quota is 0 (a new-account limit; an increase was
# requested), so the CodePipeline stages that run in CodeBuild cannot start. GitHub Actions
# builds and tests the release on GitHub's runners and then drives the SAME AWS deployment
# path: S3 -> CodeDeploy to the idle colour -> smoke tests -> manual approval -> listener swap,
# using the same scripts as CodePipeline (pipeline/deploy-idle.sh, pipeline/switch-traffic.sh).
#
# No AWS keys are stored in GitHub. Each workflow run gets short-lived credentials through
# GitHub's OpenID Connect (OIDC) provider, and only this repository's main branch and its
# "production" environment (the approval gate) can assume the role below.

variable "github_actions_enabled" {
  description = "Create the OIDC provider and IAM role used by the GitHub Actions workflows."
  type        = bool
  default     = true
}

variable "github_repository_with_ids" {
  description = "The repo as GitHub now writes it in OIDC tokens: owner@<owner id>/name@<repo id>. Find it in CloudTrail (AssumeRoleWithWebIdentity userName) or the GitHub API."
  type        = string
  default     = ""
}

locals {
  gha_count = var.github_actions_enabled ? 1 : 0
  # Subjects GitHub puts in the token: pushes/manual runs on main, and jobs that use the
  # "production" environment (the approval-gated traffic switch). GitHub now writes the
  # repo as owner@<owner id>/name@<repo id>; the plain form is kept for older tokens.
  gha_repos = compact([var.github_repository, var.github_repository_with_ids])
  gha_subjects = flatten([for r in local.gha_repos : [
    "repo:${r}:ref:refs/heads/${var.github_branch}",
    "repo:${r}:environment:production",
  ]])
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.gha_count

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "gha_assume" {
  count = local.gha_count

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.gha_subjects
    }
  }
}

resource "aws_iam_role" "github_actions" {
  count = local.gha_count

  name                 = "${local.name}-github-actions"
  description          = "Assumed by GitHub Actions (${var.github_repository}) to deploy releases blue-green."
  assume_role_policy   = data.aws_iam_policy_document.gha_assume[0].json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "gha_deploy" {
  count = local.gha_count

  statement {
    sid = "FindResourcesByName"
    actions = [
      "elasticloadbalancing:DescribeLoadBalancers",
      "elasticloadbalancing:DescribeListeners",
      "elasticloadbalancing:DescribeTargetGroups",
      "elasticloadbalancing:DescribeTargetHealth",
    ]
    resources = ["*"] # Describe calls do not support resource-level permissions
  }

  statement {
    sid       = "SwapListeners"
    actions   = ["elasticloadbalancing:ModifyListener"]
    resources = [aws_lb_listener.live.arn, aws_lb_listener.test.arn]
  }

  statement {
    sid       = "UploadReleaseBundles"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/releases/*"]
  }

  statement {
    sid     = "CodeDeployToEnvironments"
    actions = ["codedeploy:CreateDeployment", "codedeploy:GetDeployment", "codedeploy:GetDeploymentGroup"]
    resources = [
      for color in local.colors :
      "arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:deploymentgroup:${aws_codedeploy_app.main.name}/${aws_codedeploy_deployment_group.env[color].deployment_group_name}"
    ]
  }

  statement {
    sid       = "CodeDeployRevisions"
    actions   = ["codedeploy:RegisterApplicationRevision", "codedeploy:GetApplicationRevision"]
    resources = ["arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:application:${aws_codedeploy_app.main.name}"]
  }

  statement {
    sid       = "CodeDeployConfig"
    actions   = ["codedeploy:GetDeploymentConfig"]
    resources = ["arn:${local.partition}:codedeploy:${var.aws_region}:${local.account_id}:deploymentconfig:*"]
  }
}

resource "aws_iam_role_policy" "github_actions" {
  count = local.gha_count

  name   = "${local.name}-github-actions-deploy"
  role   = aws_iam_role.github_actions[0].id
  policy = data.aws_iam_policy_document.gha_deploy[0].json
}

output "github_actions_role_arn" {
  description = "Role the GitHub Actions workflows assume (set in .github/workflows/*.yml)."
  value       = try(aws_iam_role.github_actions[0].arn, null)
}
