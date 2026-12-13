# Application Load Balancer: this is where blue-green traffic switching happens.
#
#   Listener :80   (LIVE)  -> target group of the live environment   (customers)
#   Listener :8080 (TEST)  -> target group of the idle environment   (testers + pipeline checks)
#
# A release is deployed to the idle environment, tested on :8080, approved, and then the
# pipeline SWAPS the two listeners' target groups. Rollback swaps them back; the previous
# version is still running, so rollback takes seconds.

resource "aws_lb" "main" {
  name                       = "${local.name}-alb"
  load_balancer_type         = "application"
  internal                   = false
  security_groups            = [aws_security_group.alb.id]
  subnets                    = aws_subnet.public[*].id
  drop_invalid_header_fields = true
  # Disabled so `terraform destroy` can remove it during cleanup.
  enable_deletion_protection = false

  tags = { Name = "${local.name}-alb" }
}

resource "aws_lb_target_group" "env" {
  for_each = local.colors

  name                 = "${local.name}-${each.key}-tg"
  port                 = local.app_port
  protocol             = "HTTP"
  vpc_id               = aws_vpc.main.id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    path                = "/health"
    matcher             = "200"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  tags = { Name = "${local.name}-${each.key}-tg", Color = each.key }
}

resource "aws_lb_listener" "live" {
  load_balancer_arn = aws_lb.main.arn
  port              = local.live_port
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.env[var.initial_live_color].arn
  }

  # After creation, the PIPELINE decides which target group is live. Terraform must not
  # switch it back on a later apply, so changes to the action are ignored here.
  lifecycle {
    ignore_changes = [default_action]
  }

  tags = { Name = "${local.name}-live-listener" }
}

resource "aws_lb_listener" "test" {
  load_balancer_arn = aws_lb.main.arn
  port              = local.test_port
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.env[local.idle_color_initial].arn
  }

  lifecycle {
    ignore_changes = [default_action]
  }

  tags = { Name = "${local.name}-test-listener" }
}
