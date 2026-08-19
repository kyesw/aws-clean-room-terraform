# Plan-time regression test. See ../collaboration/creator/plan.tftest.hcl for the
# rationale.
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
  profile     = "mock-profile"
  region      = "us-east-1"
  name_prefix = "cr-test"

  database_name = "cr_test_creator"
  bucket        = "cr-test-creator-data-111122223333"
  table_name    = "ml_interactions"
}

# The whole point of this root: it plans with no collaboration in existence.
# membership_id is deliberately unset.
run "without_a_collaboration" {
  command = plan
}

# With the collaboration wired in, which only changes the rendered CLI command.
run "with_membership_for_the_association_command" {
  command = plan

  variables {
    membership_id = "a1b2c3d4-5678-90ab-cdef-000000000001"
  }
}

# A KMS-encrypted source. The key ARN is unknown until apply in real use, so the
# module gates its KMS statement on list LENGTH rather than on the value.
run "with_kms" {
  command = plan

  variables {
    kms_key_arns = ["arn:aws:kms:us-east-1:111122223333:key/00000000-0000-0000-0000-000000000000"]
  }
}

# Exactly one USER_ID is required, and the failure should be a named validation
# rather than something obscure from inside the module.
run "rejects_two_user_id_columns" {
  command = plan

  variables {
    schema = [
      { column_name = "user_id", column_types = ["USER_ID"] },
      { column_name = "item_id", column_types = ["USER_ID"] },
      { column_name = "event_ts", column_types = ["TIMESTAMP"] },
    ]
  }

  expect_failures = [var.schema]
}

run "rejects_no_user_id_column" {
  command = plan

  variables {
    schema = [
      { column_name = "item_id", column_types = ["ITEM_ID"] },
      { column_name = "event_ts", column_types = ["TIMESTAMP"] },
    ]
  }

  expect_failures = [var.schema]
}

# create_role = false without an ARN would leave nothing for Clean Rooms ML to
# assume.
run "rejects_byo_role_without_arn" {
  command = plan

  variables {
    create_role = false
  }

  expect_failures = [var.role_arn]
}
