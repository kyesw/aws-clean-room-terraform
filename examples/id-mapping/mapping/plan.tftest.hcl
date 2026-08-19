# Plan-time regression test.
#
# Guards the one failure mode `terraform validate` cannot see: a count or for_each
# that depends on a value not known until apply.
#
# Runs against mock providers: no AWS credentials, no API calls, no resources.
#
#   terraform test

mock_provider "aws" {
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
}
mock_provider "awscc" {}
mock_provider "time" {}

variables {
  profile     = "mock-profile"
  region      = "us-east-1"
  name_prefix = "cr-test-idmap"

  # The awscc provider regex-validates this as a lowercase hex UUID, so the mock
  # needs a realistic value rather than an EXAMPLE-style placeholder.
  membership_id        = "a1b2c3d4-5678-90ab-cdef-1234567890ab"
  source_namespace_arn = "arn:aws:entityresolution:us-east-1:111122223333:idnamespace/cr-test-creator-ids"
  target_namespace_arn = "arn:aws:entityresolution:us-east-1:222233334444:idnamespace/cr-test-member-ids"
  output_bucket        = "cr-test-creator-identity-data-111122223333"
}

run "builds_workflow_and_table" {
  command = plan
}

# The bring-your-own path: no workflow, mapping table only.
run "existing_workflow" {
  command = plan

  variables {
    create_workflow = false
    workflow_arn    = "arn:aws:entityresolution:us-east-1:111122223333:idmappingworkflow/cr_test_idmap"
  }
}
