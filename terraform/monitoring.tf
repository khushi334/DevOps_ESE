# Monitoring: log groups, alarms and a dashboard.

resource "aws_cloudwatch_log_group" "app" {
  name              = local.app_log_group
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "codedeploy_agent" {
  name              = "/${local.name}/codedeploy-agent"
  retention_in_days = var.log_retention_days
}

# Optional email notifications (alarms + approval requests). The address must confirm the
# subscription email from AWS before messages are delivered.
resource "aws_sns_topic" "notifications" {
  count = var.alarm_email != "" ? 1 : 0
  name  = "${local.name}-notifications"
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.notifications[0].arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Allow CloudWatch alarms to publish to the topic.
data "aws_iam_policy_document" "sns_alarms" {
  count = var.alarm_email != "" ? 1 : 0

  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.notifications[0].arn]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:cloudwatch:${var.aws_region}:${local.account_id}:alarm:*"]
    }
  }
}

resource "aws_sns_topic_policy" "notifications" {
  count  = var.alarm_email != "" ? 1 : 0
  arn    = aws_sns_topic.notifications[0].arn
  policy = data.aws_iam_policy_document.sns_alarms[0].json
}

locals {
  alarm_actions = var.alarm_email != "" ? [aws_sns_topic.notifications[0].arn] : []
}

# Unhealthy instances in either environment (the idle one is expected to be empty
# before its first deployment, so this alarm can fire then too).
resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  for_each = local.colors

  alarm_name          = "${local.name}-${each.key}-unhealthy-hosts"
  alarm_description   = "One or more ${each.key} instances are failing the /health check."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
    TargetGroup  = aws_lb_target_group.env[each.key].arn_suffix
  }
  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

# Server errors returned by the app (across both environments).
resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  alarm_name          = "${local.name}-app-5xx-errors"
  alarm_description   = "The application returned more than 5 server errors (5xx) in 5 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
  }
  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

# Requests the load balancer could not route to any healthy target (e.g. live environment down).
resource "aws_cloudwatch_metric_alarm" "elb_5xx" {
  alarm_name          = "${local.name}-alb-5xx-errors"
  alarm_description   = "The load balancer itself returned more than 5 errors (5xx) in 5 minutes - no healthy targets?"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
  }
  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${local.name}-blue-green"
  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title  = "Requests per environment (shows the traffic switch)"
          region = var.aws_region
          stat   = "Sum"
          period = 60
          metrics = [
            for color in ["blue", "green"] : [
              "AWS/ApplicationELB", "RequestCountPerTarget",
              "TargetGroup", aws_lb_target_group.env[color].arn_suffix,
              { label = color, color = color == "blue" ? "#1f77b4" : "#2ca02c" }
            ]
          ]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title  = "Healthy instances per environment"
          region = var.aws_region
          stat   = "Minimum"
          period = 60
          metrics = [
            for color in ["blue", "green"] : [
              "AWS/ApplicationELB", "HealthyHostCount",
              "TargetGroup", aws_lb_target_group.env[color].arn_suffix,
              "LoadBalancer", aws_lb.main.arn_suffix,
              { label = color, color = color == "blue" ? "#1f77b4" : "#2ca02c" }
            ]
          ]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 12, height = 6
        properties = {
          title  = "Errors (5xx)"
          region = var.aws_region
          stat   = "Sum"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", aws_lb.main.arn_suffix, { label = "app 5xx" }],
            ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", aws_lb.main.arn_suffix, { label = "load balancer 5xx" }]
          ]
        }
      },
      {
        type = "log", x = 12, y = 6, width = 12, height = 6
        properties = {
          title  = "Recent app requests (from CloudWatch Logs)"
          region = var.aws_region
          query  = "SOURCE '${local.app_log_group}' | fields @timestamp, color, version, method, path, status | filter message = 'request' | sort @timestamp desc | limit 50"
          view   = "table"
        }
      }
    ]
  })
}
