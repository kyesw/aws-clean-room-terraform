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

# Applied by the member who can query, with that account's credentials. The
# TARGET namespace lives in the other account, but it is only ever referenced by
# ARN — this root never needs the other party's credentials.

provider "aws" {
  region  = var.region
  profile = var.profile
}

provider "awscc" {
  region  = var.region
  profile = var.profile
}
