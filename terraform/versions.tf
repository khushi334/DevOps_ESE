terraform {
  # Terraform CLI version used to develop and test this configuration.
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Any 6.x release from 6.70 onward; the exact version is locked in .terraform.lock.hcl.
      version = ">= 6.70.0, < 7.0.0"
    }
  }

  # State is stored locally in terraform/terraform.tfstate (ignored by Git).
  # It contains resource IDs, not secrets, but must never be committed.
}
