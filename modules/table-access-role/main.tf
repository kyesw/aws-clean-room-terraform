terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.9"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  # Either the role created here, or one handed in.
  role_arn = var.create_role ? aws_iam_role.this[0].arn : var.role_arn

  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  catalog_arn  = "arn:${local.partition}:glue:${local.region}:${local.account_id}:catalog"
  database_arn = "arn:${local.partition}:glue:${local.region}:${local.account_id}:database/${var.database_name}"
  table_arns = [
    for t in var.table_names :
    "arn:${local.partition}:glue:${local.region}:${local.account_id}:table/${var.database_name}/${t}"
  ]

  bucket_arn = "arn:${local.partition}:s3:::${var.bucket_name}"
  object_arns = [
    for p in var.data_prefixes :
    "${local.bucket_arn}/${trim(p, "/")}/*"
  ]

  # Clean Rooms passes the querying membership's ID inside sts:ExternalId as a
  # Redshift-style dbuser ARN. Matching on it is what stops another customer's
  # collaboration from borrowing this role.
  external_id_patterns = [
    for id in var.query_runner_membership_ids :
    "arn:${local.partition}:*:${local.region}:*:dbuser:*/${id}*"
  ]
}

# ---------------------------------------------------------------------------
# Trust policy
#
# Two independent statements, matching the Clean Rooms confused-deputy guidance.
# They are alternatives, not an AND: Clean Rooms sets sts:ExternalId when a
# query runner drives the access and aws:SourceArn on other paths, so requiring
# both in one statement would deny legitimate calls.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "trust" {
  dynamic "statement" {
    for_each = length(local.external_id_patterns) > 0 ? [1] : []

    content {
      sid     = "AllowIfExternalIdMatches"
      effect  = "Allow"
      actions = ["sts:AssumeRole"]

      principals {
        type        = "Service"
        identifiers = ["cleanrooms.amazonaws.com"]
      }

      condition {
        test     = "ArnLike"
        variable = "sts:ExternalId"
        values   = local.external_id_patterns
      }
    }
  }

  dynamic "statement" {
    for_each = length(var.allowed_membership_arns) > 0 ? [1] : []

    content {
      sid     = "AllowIfSourceArnMatches"
      effect  = "Allow"
      actions = ["sts:AssumeRole"]

      principals {
        type        = "Service"
        identifiers = ["cleanrooms.amazonaws.com"]
      }

      condition {
        test     = "ForAnyValue:ArnEquals"
        variable = "aws:SourceArn"
        values   = var.allowed_membership_arns
      }
    }
  }

  # Pattern form, for when you know the querying account but not its membership
  # ID — the usual situation when the two accounts are managed separately and
  # the creator has not shared its membership ARN.
  dynamic "statement" {
    for_each = length(var.allowed_membership_arn_patterns) > 0 ? [1] : []

    content {
      sid     = "AllowIfSourceArnMatchesPattern"
      effect  = "Allow"
      actions = ["sts:AssumeRole"]

      principals {
        type        = "Service"
        identifiers = ["cleanrooms.amazonaws.com"]
      }

      condition {
        test     = "ForAnyValue:ArnLike"
        variable = "aws:SourceArn"
        values   = var.allowed_membership_arn_patterns
      }
    }
  }
}

# ---------------------------------------------------------------------------
# Permissions: read the Glue table metadata and the S3 data behind it
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "access" {
  statement {
    sid    = "ReadGlueMetadata"
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetTable",
      "glue:GetTables",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:BatchGetPartition",
    ]
    resources = concat([local.catalog_arn, local.database_arn], local.table_arns)
  }

  # Schema registry lookups are not resource scopable.
  statement {
    sid    = "ReadGlueSchema"
    effect = "Allow"
    actions = [
      "glue:GetSchema",
      "glue:GetSchemaVersion",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadTableData"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = local.object_arns
  }

  statement {
    sid    = "InspectDataBucket"
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
    ]
    resources = [local.bucket_arn]
  }

  dynamic "statement" {
    for_each = length(var.kms_key_arns) > 0 ? [1] : []

    content {
      sid    = "DecryptTableData"
      effect = "Allow"
      actions = [
        "kms:Decrypt",
        "kms:DescribeKey",
      ]
      resources = var.kms_key_arns
    }
  }

  dynamic "statement" {
    for_each = var.enable_lake_formation ? [1] : []

    content {
      sid       = "LakeFormationDataAccess"
      effect    = "Allow"
      actions   = ["lakeformation:GetDataAccess"]
      resources = ["*"]
    }
  }
}

resource "aws_iam_role" "this" {
  count = var.create_role ? 1 : 0

  name        = var.name
  description = "Lets AWS Clean Rooms read ${var.database_name} on behalf of a collaboration"

  assume_role_policy = data.aws_iam_policy_document.trust.json
  tags               = var.tags

  lifecycle {
    # Every trust statement is conditional, so supplying none of the inputs
    # yields a policy with zero statements. IAM then rejects it at apply with
    # "MalformedPolicyDocument: Policy has no statements", which says nothing
    # about the actual mistake.
    precondition {
      condition     = length(var.allowed_membership_arns) > 0 || length(var.allowed_membership_arn_patterns) > 0 || length(var.query_runner_membership_ids) > 0
      error_message = "No trust conditions given, so the role would have an empty trust policy. Set at least one of allowed_membership_arns, allowed_membership_arn_patterns or query_runner_membership_ids — otherwise nothing could assume the role anyway."
    }

    # An empty data_prefixes renders the ReadTableData statement with no
    # Resource key at all, and IAM rejects that at apply with
    # "MalformedPolicyDocument: Policy statement must contain resources" —
    # pointing at the policy rather than at the missing input. Catching it here
    # names the variable instead.
    #
    # Failing rather than dropping the statement is deliberate: a role that can
    # read the Glue metadata but not the S3 objects behind it applies cleanly and
    # then fails every query with AccessDenied, which is far harder to diagnose.
    precondition {
      condition     = length(var.data_prefixes) > 0
      error_message = "data_prefixes is empty, so the role would get no s3:GetObject grant. Set one S3 prefix per table in var.data_prefixes — a Clean Rooms table location is a prefix, so two tables cannot share one."
    }
  }
}

resource "aws_iam_role_policy" "this" {
  count = var.create_role ? 1 : 0

  name   = "clean-rooms-table-access"
  role   = aws_iam_role.this[0].id
  policy = data.aws_iam_policy_document.access.json
}

# Clean Rooms assumes this role the moment a configured table association is
# created, to verify it can reach the table. IAM has not necessarily propagated
# by then, so the association fails with:
#
#   AccessDenied ... cannot assume role ... to access table(s) [...]
#
# The `arn` output depends on this, so anything consuming the role waits.
resource "time_sleep" "propagation" {
  count = var.create_role ? 1 : 0

  depends_on = [
    aws_iam_role.this,
    aws_iam_role_policy.this,
  ]

  create_duration = "${var.propagation_seconds}s"
}
