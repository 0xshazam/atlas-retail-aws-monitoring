terraform {
  required_version = ">= 1.5, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.23, < 7.0"
    }
  }

  # Local state: keep terraform.tfstate in this folder and out of Git.
}

provider "aws" {
  region              = var.region
  profile             = var.aws_profile
  allowed_account_ids = [var.expected_account_id]

  default_tags {
    tags = {
      Projet    = "atelier-c5"
      ManagedBy = "Terraform"
    }
  }
}

data "aws_caller_identity" "current" {}
