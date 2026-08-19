terraform {
  required_version = ">= 1.9" # cross-variable validation below

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    awscc = {
      source  = "hashicorp/awscc"
      version = "~> 1.90"
    }
  }
}

# Single account, single state. No aliases: this root only ever touches the
# creator's account.

provider "aws" {
  region  = var.region
  profile = var.profile
}

provider "awscc" {
  region  = var.region
  profile = var.profile
}
