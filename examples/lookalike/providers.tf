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

# Applied by whichever party owns the lookalike model, with that account's
# credentials. There is no second provider and no reference to the other account:
# a lookalike model trains only on its owner's data, so everything here is
# single-account by construction.

provider "aws" {
  region  = var.region
  profile = var.profile
}

provider "awscc" {
  region  = var.region
  profile = var.profile
}
