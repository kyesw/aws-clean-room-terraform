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

  create_role = var.create_role
  role_arn    = local.create_role ? aws_iam_role.this[0].arn : var.role_arn

  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

# ---------------------------------------------------------------------------
# Service role Clean Rooms ML assumes to read the training data
#
# SourceArn is a wildcard over training datasets because the dataset ARN does
# not exist until after the role does.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "trust" {
  count = local.create_role ? 1 : 0

  statement {
    sid     = "AllowCleanRoomsMLAssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["cleanrooms-ml.amazonaws.com"]
    }

    condition {
      test     = "StringEqualsIfExists"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }

    condition {
      test     = "ArnLikeIfExists"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:cleanrooms-ml:${local.region}:${local.account_id}:training-dataset/*"]
    }
  }
}

data "aws_iam_policy_document" "access" {
  count = local.create_role ? 1 : 0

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
      "glue:GetUserDefinedFunctions",
    ]
    resources = concat(
      [
        "arn:${local.partition}:glue:${local.region}:${local.account_id}:catalog",
        "arn:${local.partition}:glue:${local.region}:${local.account_id}:database/${var.database_name}",
        "arn:${local.partition}:glue:${local.region}:${local.account_id}:database/default",
      ],
      [for t in local.table_names :
        "arn:${local.partition}:glue:${local.region}:${local.account_id}:table/${var.database_name}/${t}"
      ],
    )
  }

  statement {
    sid       = "InspectBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:${local.partition}:s3:::${var.bucket_name}"]

    condition {
      test     = "StringEquals"
      variable = "s3:ResourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "ReadTrainingData"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["arn:${local.partition}:s3:::${var.bucket_name}/*"]

    condition {
      test     = "StringEquals"
      variable = "s3:ResourceAccount"
      values   = [local.account_id]
    }
  }

  dynamic "statement" {
    for_each = length(var.kms_key_arns) > 0 ? [1] : []

    content {
      sid       = "DecryptTrainingData"
      effect    = "Allow"
      actions   = ["kms:Decrypt", "kms:DescribeKey"]
      resources = var.kms_key_arns
    }
  }
}

resource "aws_iam_role" "this" {
  count = local.create_role ? 1 : 0

  name               = "${var.name}-training-data"
  description        = "Lets AWS Clean Rooms ML read training data for ${var.name}"
  assume_role_policy = data.aws_iam_policy_document.trust[0].json
  tags               = var.tags
}

resource "aws_iam_role_policy" "this" {
  count = local.create_role ? 1 : 0

  name   = "training-data-access"
  role   = aws_iam_role.this[0].id
  policy = data.aws_iam_policy_document.access[0].json
}

# Clean Rooms ML validates the role the moment CreateTrainingDataset is called,
# and IAM has not necessarily propagated by then. Observed on a first apply: the
# role and its policy created in ~2s, the training dataset then failed, and an
# identical re-apply moments later succeeded with no changes.
#
# Same shape as the waits in modules/table-access-role and modules/membership.
# Only costs anything on the run that creates the role.
resource "time_sleep" "propagation" {
  count = local.create_role ? 1 : 0

  depends_on = [
    aws_iam_role.this,
    aws_iam_role_policy.this,
  ]

  create_duration = "${var.propagation_seconds}s"
}

# ---------------------------------------------------------------------------
# Training dataset
# ---------------------------------------------------------------------------
locals {
  table_names = [for d in var.datasets : d.table_name]
}

resource "awscc_cleanroomsml_training_dataset" "this" {
  name        = var.name
  description = var.description
  role_arn    = local.role_arn

  training_data = [for d in var.datasets : {
    type = d.type

    input_config = {
      data_source = {
        glue_data_source = {
          database_name = var.database_name
          table_name    = d.table_name

          # Defaulted to this account rather than left null. The API always
          # returns a catalog_id, so a null here reads back as a permanent diff —
          # and because training_data forces replacement, every subsequent plan
          # wants to destroy and recreate the training dataset. That takes any
          # audience model trained from it with it.
          #
          # Same failure mode as payment_configuration in modules/membership: the
          # API populates what you omit, so omitting it is not neutral.
          catalog_id = coalesce(d.catalog_id, local.account_id)
        }
      }

      # Column roles are what Clean Rooms ML uses to build the model: exactly one
      # USER_ID, plus ITEM_ID / TIMESTAMP / CATEGORICAL_FEATURE / NUMERICAL_FEATURE.
      schema = [for c in d.schema : {
        column_name  = c.column_name
        column_types = c.column_types
      }]
    }
  }]

  tags = local.tags

  lifecycle {
    # training_data is create-only — any change to it forces replacement — and the
    # service returns the schema list in a DIFFERENT ORDER than it was sent. State
    # comes back as e.g. [item_id, event_ts, user_id] for a config written
    # [user_id, item_id, event_ts], so awscc sees a list diff on every plan even
    # when nothing changed.
    #
    # That combination is destructive rather than merely noisy: a routine apply
    # would destroy and recreate the training dataset, and any audience model
    # trained from it goes with it. The ordering is not documented and is not
    # alphabetical, so writing the config to match it is not a fix.
    #
    # Same reasoning as ignore_changes = [members] in modules/collaboration.
    #
    # Consequence: edits to var.datasets are ignored after creation. A training
    # dataset is metadata over a Glue table, so in practice you change the table,
    # not this. To genuinely change the schema, force it:
    #
    #   terraform apply -replace=module.<name>.awscc_cleanroomsml_training_dataset.this
    #
    # and retrain any audience model afterwards.
    ignore_changes = [training_data]
  }

  depends_on = [
    aws_iam_role_policy.this,
    time_sleep.propagation,
  ]
}
