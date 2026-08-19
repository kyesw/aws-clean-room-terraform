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
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  # These drive count, so they must be resolvable during plan. Whether
  # var.results is null is known even when the bucket name inside it is a
  # not-yet-created bucket — which is why results is one nullable object rather
  # than a set of flat arguments.
  configure_results     = var.results != null
  configure_job_results = var.results == null ? false : var.results.job_key_prefix != null

  create_role      = local.configure_results && var.create_results_role && var.results_role_arn == null
  results_role_arn = local.create_role ? aws_iam_role.results[0].arn : var.results_role_arn

  result_prefixes = var.results == null ? [] : distinct([
    for p in [var.results.key_prefix, var.results.job_key_prefix] : trim(p, "/") if p != null
  ])

  # Fully populated, defaulting each cost centre to false, because the API
  # returns every cost centre whether or not it was supplied. A null
  # sub-attribute here would read back as a permanent diff.
  payment = var.payment_configuration == null ? null : {
    query_compute = {
      is_responsible = coalesce(var.payment_configuration.query_compute_is_responsible, false)
    }
    job_compute = {
      is_responsible = coalesce(var.payment_configuration.job_compute_is_responsible, false)
    }
    machine_learning = {
      model_training = {
        is_responsible = coalesce(var.payment_configuration.model_training_is_responsible, false)
      }
      model_inference = {
        is_responsible = coalesce(var.payment_configuration.model_inference_is_responsible, false)
      }
      synthetic_data_generation = {
        is_responsible = coalesce(var.payment_configuration.synthetic_data_generation_is_responsible, false)
      }
    }
  }

  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

# ---------------------------------------------------------------------------
# Service role Clean Rooms assumes to write query and job results to S3.
#
# The trust policy is scoped to memberships in this account rather than to one
# specific membership ID. Narrowing it to a single membership would create a
# dependency cycle: the membership needs the role ARN for its default result
# configuration, and the role would need the membership ID for its trust policy.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "results_trust" {
  count = local.create_role ? 1 : 0

  statement {
    sid     = "AllowCleanRoomsToWriteResults"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["cleanrooms.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:cleanrooms:${local.region}:${local.account_id}:membership/*"]
    }
  }
}

data "aws_iam_policy_document" "results" {
  count = local.create_role ? 1 : 0

  statement {
    sid    = "WriteResults"
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:AbortMultipartUpload",
    ]
    resources = [
      for p in local.result_prefixes :
      "arn:${local.partition}:s3:::${var.results.bucket}/${p}/*"
    ]
  }

  statement {
    sid    = "InspectResultsBucket"
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
    ]
    resources = ["arn:${local.partition}:s3:::${var.results.bucket}"]
  }

  # A list rather than a nullable string: the length is known during plan even
  # when the key ARN itself comes from a KMS key being created in the same run.
  dynamic "statement" {
    for_each = length(var.results.kms_key_arns) > 0 ? [1] : []

    content {
      sid    = "EncryptResults"
      effect = "Allow"
      actions = [
        "kms:Encrypt",
        "kms:Decrypt",
        "kms:GenerateDataKey",
        "kms:DescribeKey",
      ]
      resources = var.results.kms_key_arns
    }
  }
}

resource "aws_iam_role" "results" {
  count = local.create_role ? 1 : 0

  name               = coalesce(var.results_role_name, "${var.name_prefix}-cleanrooms-results")
  description        = "Lets AWS Clean Rooms write collaboration results for ${var.name_prefix}"
  assume_role_policy = data.aws_iam_policy_document.results_trust[0].json
  tags               = var.tags
}

resource "aws_iam_role_policy" "results" {
  count = local.create_role ? 1 : 0

  name   = "results-write"
  role   = aws_iam_role.results[0].id
  policy = data.aws_iam_policy_document.results[0].json
}

# ---------------------------------------------------------------------------
# Service-linked role
#
# Clean Rooms refuses to create a membership until AWSServiceRoleForAWSCleanRooms
# exists in the account — it is what lets the service publish CloudWatch metrics.
# The failure is a generic "Service Linked Role does not exist" from Cloud
# Control, so it is worth creating up front.
#
# The role is account-global, not per-membership. See the variable docs for when
# to turn this off.
# ---------------------------------------------------------------------------
resource "aws_iam_service_linked_role" "cleanrooms" {
  count = var.create_service_linked_role ? 1 : 0

  aws_service_name = "cleanrooms.amazonaws.com"
  description      = "Lets AWS Clean Rooms publish metrics for this account"
}

# IAM is eventually consistent, and Clean Rooms reads the role through its own
# cache: CreateRole returns in about a second, but CreateMembership still fails
# with "Service Linked Role does not exist" for some time afterwards.
# depends_on alone does not help — the role genuinely exists by then, Clean Rooms
# just cannot see it yet.
#
# This only waits when the role is actually created, so it costs nothing on
# subsequent applies.
resource "time_sleep" "service_linked_role_propagation" {
  count = var.create_service_linked_role ? 1 : 0

  depends_on      = [aws_iam_service_linked_role.cleanrooms]
  create_duration = "${var.service_linked_role_propagation_seconds}s"
}

# ---------------------------------------------------------------------------
# Membership
# ---------------------------------------------------------------------------
resource "awscc_cleanrooms_membership" "this" {
  collaboration_identifier = var.collaboration_id

  query_log_status   = var.query_log_status
  job_log_status     = var.job_log_status
  is_metrics_enabled = var.is_metrics_enabled

  payment_configuration = local.payment

  # Where SQL query results land by default. Required for members who can only
  # receive results; optional (but convenient) for members who can query.
  default_result_configuration = local.configure_results ? {
    role_arn = local.results_role_arn
    output_configuration = {
      s3 = {
        bucket             = var.results.bucket
        key_prefix         = trim(var.results.key_prefix, "/")
        result_format      = var.results.format
        single_file_output = var.results.single_file_output
      }
    }
  } : null

  # PySpark job results. Note the job variant has no result_format or
  # single_file_output — the job itself controls its output layout.
  default_job_result_configuration = local.configure_job_results ? {
    role_arn = local.results_role_arn
    output_configuration = {
      s3 = {
        bucket     = var.results.bucket
        key_prefix = trim(var.results.job_key_prefix, "/")
      }
    }
  } : null

  tags = local.tags

  lifecycle {
    precondition {
      condition = !local.configure_results || local.results_role_arn != null
      error_message = join(" ", [
        "results is set but no role is available to write to it.",
        "Either leave create_results_role at its default of true,",
        "or supply results_role_arn.",
      ])
    }
  }

  depends_on = [
    aws_iam_role_policy.results,
    time_sleep.service_linked_role_propagation,
  ]
}
