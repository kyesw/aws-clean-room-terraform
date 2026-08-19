# Plan-time regression test. See ../../collaboration/creator/plan.tftest.hcl for
# the rationale.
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
# sitting there and fail for everyone else. Keep these runs self-contained.
variables {
  profile       = "mock-profile"
  region        = "us-east-1"
  name_prefix   = "cr-test"
  membership_id = "a1b2c3d4-5678-90ab-cdef-000000000001"

  identity_database_name = "cr_test_creator_identity"
  identity_bucket        = "cr-test-creator-identity-data-111122223333"
}

# A SOURCE points straight at its Glue table — no matching workflow.
run "source_namespace" {
  command = plan

  variables {
    namespace_type = "SOURCE"
  }
}

# A TARGET additionally builds a canonicalising matching workflow, and uses THAT
# as its input source rather than the Glue table. This is the asymmetry the module
# exists to hide, so it is worth planning both.
run "target_namespace_builds_a_matching_workflow" {
  command = plan

  variables {
    namespace_type = "TARGET"
  }
}

# Encrypted identity graph. The key ARN is unknown until apply in real use, so the
# module gates its KMS statement on list LENGTH rather than on the value — this
# catches a regression where that becomes value-dependent.
run "with_kms" {
  command = plan

  variables {
    namespace_type        = "TARGET"
    identity_kms_key_arns = ["arn:aws:kms:us-east-1:111122223333:key/00000000-0000-0000-0000-000000000000"]
  }
}

run "rejects_bad_namespace_type" {
  command = plan

  variables {
    namespace_type = "BOTH"
  }

  expect_failures = [var.namespace_type]
}

run "rejects_non_uuid_membership" {
  command = plan

  variables {
    membership_id = "not-a-uuid"
  }

  expect_failures = [var.membership_id]
}
