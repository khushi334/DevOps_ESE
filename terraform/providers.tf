provider "aws" {
  region = var.aws_region
  # Credentials come from the named AWS CLI profile on your machine (~/.aws).
  # No access keys are ever written in Terraform files.
  profile = var.aws_profile

  # Every resource gets these tags, so project resources are easy to find and clean up.
  default_tags {
    tags = {
      Project   = "UC03-BlueGreen"
      App       = "black-friday-storefront"
      ManagedBy = "Terraform"
    }
  }
}
