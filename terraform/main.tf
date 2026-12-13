# Shared values and lookups used by the other files.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

# Latest Amazon Linux 2023 AMI, published by AWS in a public SSM parameter.
data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  name       = var.project_name
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  azs        = slice(data.aws_availability_zones.available.names, 0, 2)

  # The two production environments.
  colors = toset(["blue", "green"])

  # Port the Node.js app listens on inside each instance.
  app_port = 3001

  # Ports on the load balancer: live traffic and the test listener for the idle environment.
  live_port = 80
  test_port = 8080

  idle_color_initial = var.initial_live_color == "blue" ? "green" : "blue"

  app_log_group = "/${local.name}/app"
}
