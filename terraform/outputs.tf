output "live_url" {
  description = "Production site (whichever colour is live)."
  value       = "http://${aws_lb.main.dns_name}"
}

output "test_url" {
  description = "Test listener serving the IDLE colour (review a release here before approving)."
  value       = "http://${aws_lb.main.dns_name}:${local.test_port}"
}

output "github_connection_arn" {
  description = "Complete this connection once in the AWS console before the pipeline can read GitHub."
  value       = aws_codestarconnections_connection.github.arn
}

output "github_connection_status" {
  description = "PENDING until completed in the console; must be AVAILABLE."
  value       = aws_codestarconnections_connection.github.connection_status
}

output "pipeline_name" {
  value = aws_codepipeline.main.name
}

output "artifacts_bucket" {
  value = aws_s3_bucket.artifacts.bucket
}

output "app_log_group" {
  value = aws_cloudwatch_log_group.app.name
}

output "dashboard_name" {
  value = aws_cloudwatch_dashboard.main.dashboard_name
}

output "rollback_command" {
  description = "Roll back live traffic to the previous colour."
  value       = "aws codebuild start-build --project-name ${aws_codebuild_project.rollback.name} --region ${var.aws_region} --profile ${var.aws_profile}"
}
