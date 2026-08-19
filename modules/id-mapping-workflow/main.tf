terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.90"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.9"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  role_arn = var.create_role ? aws_iam_role.this[0].arn : var.role_arn
}

# ---------------------------------------------------------------------------
# Service role Entity Resolution assumes to run the mapping job.
#
# It reads BOTH ID namespaces — one of which lives in the other account — and
# writes the resolved pairs to S3. The cross-account read is permitted by the
# resource policies Clean Rooms writes on the namespaces when the associations
# are created with manage_resource_policies = true.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "trust" {
  count = var.create_role ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["entityresolution.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "access" {
  count = var.create_role ? 1 : 0

  statement {
    sid    = "ReadIdNamespaces"
    effect = "Allow"
    actions = [
      "entityresolution:GetIdNamespace",
      "entityresolution:GetIdMappingWorkflow",
      "entityresolution:GetMatchingWorkflow",
      "entityresolution:StartIdMappingJob",
    ]
    resources = concat([var.source_namespace_arn], [var.target_namespace_arn])
  }

  statement {
    sid    = "WriteMappingOutput"
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:GetBucketLocation",
      "s3:AbortMultipartUpload",
    ]
    resources = [
      "arn:${local.partition}:s3:::${var.output_bucket}",
      "arn:${local.partition}:s3:::${var.output_bucket}/*",
    ]
  }

  dynamic "statement" {
    for_each = length(var.kms_key_arns) > 0 ? [1] : []

    content {
      sid    = "UseKeys"
      effect = "Allow"
      actions = [
        "kms:Decrypt",
        "kms:DescribeKey",
        "kms:GenerateDataKey",
      ]
      resources = var.kms_key_arns
    }
  }
}

resource "aws_iam_role" "this" {
  count = var.create_role ? 1 : 0

  name               = "${var.name}-id-mapping"
  description        = "Lets AWS Entity Resolution run the ${var.name} ID mapping job"
  assume_role_policy = data.aws_iam_policy_document.trust[0].json
  tags               = var.tags
}

resource "aws_iam_role_policy" "this" {
  count = var.create_role ? 1 : 0

  name   = "id-mapping-access"
  role   = aws_iam_role.this[0].id
  policy = data.aws_iam_policy_document.access[0].json
}

resource "time_sleep" "propagation" {
  count = var.create_role ? 1 : 0

  depends_on      = [aws_iam_role_policy.this]
  create_duration = "${var.propagation_seconds}s"
}

# ---------------------------------------------------------------------------
# The ID mapping workflow
#
# Takes the two ID namespaces — SOURCE and TARGET — and computes the
# correspondence between their ID spaces. Creating it does not run it; a mapping
# job populates the Clean Rooms ID mapping table afterwards.
# ---------------------------------------------------------------------------
resource "awscc_entityresolution_id_mapping_workflow" "this" {
  workflow_name = replace(var.name, "-", "_")
  description   = "Translates ${var.name} source IDs into target IDs"

  role_arn = local.role_arn

  input_source_config = [
    {
      input_source_arn = var.source_namespace_arn
      type             = "SOURCE"
    },
    {
      input_source_arn = var.target_namespace_arn
      type             = "TARGET"
    },
  ]

  id_mapping_techniques = {
    id_mapping_type = "RULE_BASED"

    rule_based_properties = {
      # ONE_SOURCE_TO_ONE_TARGET: each source ID resolves to a single target ID,
      # which is what a translation table needs.
      attribute_matching_model = var.attribute_matching_model
      record_matching_model    = var.record_matching_model

      # Whose namespace rule definitions to use.
      rule_definition_type = var.rule_definition_type

      # The workflow needs its own rules too, matching on the attribute both
      # parties share. Note the API accepts an empty set on CREATE but rejects it
      # on UPDATE ("expected minimum item count: 1"), so always supply them.
      rules = [
        for k in var.match_keys : {
          rule_name     = k
          matching_keys = [k]
        }
      ]
    }
  }

  output_source_config = [{
    output_s3_path = var.output_s3_path
    kms_arn        = length(var.kms_key_arns) > 0 ? var.kms_key_arns[0] : null
  }]

  depends_on = [time_sleep.propagation]
}
