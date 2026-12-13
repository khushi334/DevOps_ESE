# Two permanent environments: BLUE and GREEN.
# Each is an Auto Scaling group (size 1 by default) registered with its own target group.
# CodeDeploy installs releases onto them; the load balancer decides which one is live.

locals {
  # CloudWatch agent configuration (rendered into user data).
  cloudwatch_agent_config = {
    for color in local.colors : color => jsonencode({
      agent = { run_as_user = "root" }
      logs = {
        logs_collected = {
          files = {
            collect_list = [
              {
                file_path       = "/var/log/blackfriday/app.log"
                log_group_name  = local.app_log_group
                log_stream_name = "${color}/{instance_id}"
              },
              {
                file_path       = "/var/log/aws/codedeploy-agent/codedeploy-agent.log"
                log_group_name  = aws_cloudwatch_log_group.codedeploy_agent.name
                log_stream_name = "${color}/{instance_id}"
              },
              {
                file_path       = "/opt/codedeploy-agent/deployment-root/deployment-logs/codedeploy-agent-deployments.log"
                log_group_name  = aws_cloudwatch_log_group.codedeploy_agent.name
                log_stream_name = "${color}/{instance_id}/deployments"
              }
            ]
          }
        }
      }
    })
  }
}

resource "aws_launch_template" "env" {
  for_each = local.colors

  name_prefix   = "${local.name}-${each.key}-"
  image_id      = data.aws_ssm_parameter.al2023_ami.insecure_value
  instance_type = var.instance_type

  iam_instance_profile {
    arn = aws_iam_instance_profile.ec2.arn
  }

  vpc_security_group_ids = [aws_security_group.app.id]

  # Require IMDSv2 (session tokens) for the instance metadata service.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  monitoring {
    enabled = false # detailed (1-minute) monitoring costs extra; basic monitoring is free
  }

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tftpl", {
    color             = each.key
    region            = var.aws_region
    cloudwatch_config = local.cloudwatch_agent_config[each.key]
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${local.name}-${each.key}", Color = each.key }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${local.name}-${each.key}", Color = each.key }
  }

  tags = { Color = each.key }
}

resource "aws_autoscaling_group" "env" {
  for_each = local.colors

  name                = "${local.name}-${each.key}-asg"
  min_size            = var.instances_per_environment
  max_size            = var.instances_per_environment
  desired_capacity    = var.instances_per_environment
  vpc_zone_identifier = aws_subnet.public[*].id
  target_group_arns   = [aws_lb_target_group.env[each.key].arn]

  # EC2 status checks decide instance replacement. (With "ELB" checks, a deliberately broken
  # release would cause the instance to be replaced in a loop during the rollback demo.)
  health_check_type         = "EC2"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.env[each.key].id
    version = aws_launch_template.env[each.key].latest_version
  }

  tag {
    key                 = "Color"
    value               = each.key
    propagate_at_launch = true
  }

  # Deployment-group lifecycle hooks are added by CodeDeploy, not Terraform.
  lifecycle {
    ignore_changes = [initial_lifecycle_hook]
  }
}
