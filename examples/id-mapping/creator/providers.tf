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
    time = {
      source  = "hashicorp/time"
      version = "~> 0.9"
    }
  }
}

# Applied with THIS account's credentials only. An ID namespace and its supporting
# Entity Resolution assets are entirely account-local; nothing here reaches into
# the other party's account.

provider "aws" {
  region  = var.region
  profile = var.profile
}

provider "awscc" {
  region  = var.region
  profile = var.profile
}
