variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "ap-south-1"
}

variable "aws_profile" {
  description = "Named AWS CLI profile used by Terraform (credentials stay in ~/.aws, never in code)."
  type        = string
  default     = "uc03-dev"
}

variable "project_name" {
  description = "Prefix for resource names. Must not contain 'blue' or 'green' (deploy scripts detect the colour from names)."
  type        = string
  default     = "uc03-bf"

  validation {
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.project_name)) && !strcontains(var.project_name, "blue") && !strcontains(var.project_name, "green")
    error_message = "project_name must be 3-20 characters of a-z, 0-9 or '-', and must not contain 'blue' or 'green'."
  }
}

# ---------------- Network ----------------

variable "vpc_cidr" {
  description = "Address range of the project VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "Two public subnets in two Availability Zones (an ALB requires at least two)."
  type        = list(string)
  default     = ["10.20.1.0/24", "10.20.2.0/24"]

  validation {
    condition     = length(var.public_subnet_cidrs) == 2
    error_message = "Exactly two public subnet CIDRs are required."
  }
}

variable "allowed_http_cidrs" {
  description = "Who may open the LIVE site on port 80."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "test_listener_cidrs" {
  description = <<-EOT
    Who may open the TEST listener (port 8080), which serves the idle environment.
    The pipeline's validation step calls it from CodeBuild (public AWS addresses), so restricting
    it to your own IP will make that step fail unless CodeBuild's address ranges are added too.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# ---------------- Compute ----------------

variable "instance_type" {
  description = "EC2 instance type for each environment."
  type        = string
  default     = "t3.micro"
}

variable "instances_per_environment" {
  description = "Instances in each of the blue and green Auto Scaling groups."
  type        = number
  default     = 1

  validation {
    condition     = var.instances_per_environment >= 1 && var.instances_per_environment <= 2
    error_message = "Use 1 or 2 instances per environment for this project."
  }
}

variable "initial_live_color" {
  description = "Environment that receives live traffic when the infrastructure is first created. Afterwards the pipeline controls this."
  type        = string
  default     = "blue"

  validation {
    condition     = contains(["blue", "green"], var.initial_live_color)
    error_message = "initial_live_color must be blue or green."
  }
}

# ---------------- CI/CD ----------------

variable "github_repository" {
  description = "GitHub repository the pipeline builds from, in the form owner/name."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "github_branch" {
  description = "Branch that triggers the pipeline."
  type        = string
  default     = "main"
}

variable "codebuild_image" {
  description = "CodeBuild managed image (supports Node.js 22 via runtime-versions)."
  type        = string
  default     = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
}

# ---------------- Monitoring ----------------

variable "log_retention_days" {
  description = "How long CloudWatch keeps logs. Short retention keeps storage cost low."
  type        = number
  default     = 7
}

variable "enable_https_cdn" {
  description = "Create CloudFront distributions that give the live and test sites HTTPS links. New AWS accounts must first be verified by AWS Support for CloudFront; until then leave this false."
  type        = bool
  default     = false
}

variable "codepipeline_auto_trigger" {
  description = "Start CodePipeline automatically on every push. Set false while GitHub Actions deploys (only one CI/CD system should react to a push)."
  type        = bool
  default     = true
}

variable "alarm_email" {
  description = "Optional email for alarm and approval notifications. Leave empty to skip email (alarms still show in the console)."
  type        = string
  default     = ""
}
