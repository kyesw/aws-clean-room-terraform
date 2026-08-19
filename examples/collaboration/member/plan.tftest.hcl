# Plan-time regression test. See ../creator/plan.tftest.hcl for the rationale.
#
#   terraform test

mock_provider "aws" {
  # The provider validates these JSON strings at plan time, so the mock has to
  # return something parseable rather than a random placeholder.
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  # Account IDs are length-validated by the awscc provider, so the mock needs a
  # realistic 12 digit value rather than a random placeholder.
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
}
mock_provider "awscc" {}

# Every variable a run needs must be set here or in the run itself.
#
# `terraform test` DOES load terraform.tfvars from the root under test, so a run
# that omits an input can pass on a machine that happens to have a real tfvars
# sitting there and fail for everyone else. Keep these runs self-contained: they
# must pass in a fresh clone, where only terraform.tfvars.example exists.
variables {
  profile          = "mock-profile"
  region           = "us-east-1"
  collaboration_id = "a1b2c3d4-5678-90ab-cdef-000000000000"

  # Stand-ins for the data lake. Fake but well-formed: nothing is created, and
  # the mocked providers never resolve them.
  database_name = "cr_test_member"
  bucket        = "cr-test-member-data-222233334444"
  data_prefixes = ["transactions"]
}

# Joining only — the mode the quickstart uses.
run "minimal_without_data_plane" {
  command = plan

  variables {
    name_prefix     = "cr-test-min"
    contribute_data = false
  }
}

# Contributing a table, with the creator's membership ARN shared.
run "full_with_exact_membership_arn" {
  command = plan

  variables {
    name_prefix                 = "cr-test-full"
    contribute_data             = true
    query_runner_account_id     = "111122223333"
    query_runner_membership_id  = "a1b2c3d4-5678-90ab-cdef-000000000001"
    query_runner_membership_arn = "arn:aws:cleanrooms:us-east-1:111122223333:membership/a1b2c3d4-5678-90ab-cdef-000000000001"
  }
}

# Contributing a table when the creator shared only its account ID, so the trust
# policy falls back to the membership ARN pattern.
run "full_with_arn_pattern_fallback" {
  command = plan

  variables {
    name_prefix             = "cr-test-pat"
    contribute_data         = true
    query_runner_account_id = "111122223333"
  }
}

# The likeliest first-apply mistake: contribute_data defaults to true and
# configured_tables ships with an entry, so a tfvars carrying only the required
# section reaches the table access role with nowhere to read from. Caught by a
# variable validation rather than by MalformedPolicyDocument mid-apply.
run "rejects_contributed_data_without_wiring" {
  command = plan

  variables {
    name_prefix     = "cr-test-bad"
    contribute_data = true
    database_name   = null
    bucket          = null
    data_prefixes   = []
  }

  expect_failures = [var.contribute_data]
}
