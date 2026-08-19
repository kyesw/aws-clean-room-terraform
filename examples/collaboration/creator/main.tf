##############################################################################
# Scenario 2, phase 1: the creator side.
#
# Applied on its own, in the creator's account, with its own state file. The
# member account is invited but does nothing here — it joins later by applying
# ../member, which is what "accepting the collaboration" means in Clean Rooms.
#
# The `member_tfvars` output prints exactly what the member needs.
#
# Your S3 data and Glue catalog are prerequisites — Clean Rooms reads them in
# place and nothing here creates or moves them. Set contribute_data = false to skip
# exposing tables entirely and test only the collaboration and membership
# mechanics, in which case none of that wiring is needed.
##############################################################################

locals {
  tags = merge(var.tags, { Project = var.name_prefix })

  # Profiles are committed, so they must never contain an account ID. They write
  # the tokens SELF and PARTNER instead, resolved here.
  account_self    = data.aws_caller_identity.current.account_id
  account_partner = var.member_account_id

  collaboration_name        = coalesce(var.collaboration.name, "${var.name_prefix}-collaboration")
  collaboration_description = coalesce(var.collaboration.description, "Split-account collaboration created by ${var.creator_display_name}")

  artifact_prefix = trim(var.analysis_artifact_prefix, "/")

  # "" when there is no prefix, otherwise "prefix/". modules/data-upload omits the
  # separator for an empty prefix, so building keys the same way here is what
  # keeps a template's entry_point pointing at the object that was actually
  # uploaded — set analysis_artifact_prefix = "" and a naive "${prefix}/${key}"
  # would ask for "/job.py" while the upload wrote "job.py", which fails only when
  # the job is run.
  artifact_key_prefix = local.artifact_prefix == "" ? "" : "${local.artifact_prefix}/"

  # Translate the short field names on var.payment into the *_is_responsible
  # shape the modules take. Both the assignment on the collaboration and this
  # account's own confirmation read from here, which is what stops the two
  # drifting apart — a mismatch fails at CreateMembership, on the other party's
  # apply rather than this one.

  # All three read variables only, so they are known during plan and safe to
  # drive count.
  results_kms_enabled   = length(var.results.kms_key_arns) > 0
  create_results_bucket = var.results.enabled && var.results.create_bucket ? 1 : 0

  # one() yields null when the bucket is not created here.
  results_bucket = var.results.create_bucket ? one(aws_s3_bucket.results[*].id) : var.results.bucket

  # Null switches off the default result configuration entirely, in which case
  # the query runner supplies a destination per query.
  results = var.results.enabled ? {
    bucket             = local.results_bucket
    key_prefix         = var.results.key_prefix
    format             = var.results.format
    single_file_output = var.results.single_file_output
    kms_key_arns       = var.results.kms_key_arns
    job_key_prefix     = var.results.job_key_prefix
  } : null

  payment_creator = {
    query_compute_is_responsible             = var.payment.creator.query_compute
    job_compute_is_responsible               = var.payment.creator.job_compute
    model_training_is_responsible            = var.payment.creator.model_training
    model_inference_is_responsible           = var.payment.creator.model_inference
    synthetic_data_generation_is_responsible = var.payment.creator.synthetic_data_generation
  }

  payment_member = {
    query_compute_is_responsible             = var.payment.member.query_compute
    job_compute_is_responsible               = var.payment.member.job_compute
    model_training_is_responsible            = var.payment.member.model_training
    model_inference_is_responsible           = var.payment.member.model_inference
    synthetic_data_generation_is_responsible = var.payment.member.synthetic_data_generation
  }

  contribute_data = var.contribute_data ? 1 : 0

  # True when any template is PySpark, so the artifact bucket and role only exist
  # when they are actually needed. Known at plan time: it reads a variable.
  pyspark_templates = [for k, t in var.analysis_templates : k if t.format == "PYSPARK_1_0"]
  needs_artifacts   = length(local.pyspark_templates) > 0 ? 1 : 0

  # One entry per configured table, keyed by the name queries reference in SQL.
  tables = var.contribute_data ? var.configured_tables : {}

  # The access role needs every distinct Glue table behind those entries. Two
  # configured tables over one Glue table collapse to a single grant.
  glue_table_names = distinct([
    for k, t in local.tables : t.table_name
  ])
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

##############################################################################
# Collaboration
##############################################################################

module "collaboration" {
  source = "../../../modules/collaboration"

  name                 = local.collaboration_name
  description          = local.collaboration_description
  creator_display_name = var.creator_display_name

  creator_member_abilities    = var.abilities.creator
  creator_ml_member_abilities = var.abilities.creator_ml

  # The invitation. Until this account ID appears here, the member cannot create
  # a membership — the invitation is the members list, there is no separate
  # invite API. This list is immutable through Terraform, so get it right now.
  members = [{
    account_id          = var.member_account_id
    display_name        = var.member_display_name
    member_abilities    = var.abilities.member
    ml_member_abilities = var.abilities.member_ml

    # What the creator assigns this member. The member must confirm the same
    # values in its own root, or its apply fails.
    payment_configuration = local.payment_member
  }]

  creator_payment_configuration = local.payment_creator

  query_log_status   = var.logging.collaboration_query_log_status
  job_log_status     = var.logging.collaboration_job_log_status
  is_metrics_enabled = var.logging.metrics_enabled

  analytics_engine           = var.collaboration.analytics_engine
  allowed_result_regions     = var.collaboration.allowed_result_regions
  auto_approved_change_types = var.collaboration.auto_approved_change_types
  data_encryption_metadata   = var.collaboration.data_encryption_metadata

  tags = local.tags
}

##############################################################################
# Results bucket and the creator's own membership
#
# The creator joins immediately here. It could equally defer — a collaboration
# with no creator membership is valid, the creator just shows as "Invited".
##############################################################################

# ---------------------------------------------------------------------------
# Results destination
#
# Created here only when var.results.create_bucket is true; otherwise
# var.results.bucket is expected to already exist. Both gates read variables, so
# they resolve during plan.
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "results" {
  count = local.create_results_bucket

  bucket = coalesce(var.results.bucket, "${var.name_prefix}-results-${data.aws_caller_identity.current.account_id}")

  # Results accumulate on every query, so a destroy fails unless they are swept
  # with the bucket. Safe for a test collaboration.
  force_destroy = var.results.force_destroy

  tags = local.tags
}

resource "aws_s3_bucket_public_access_block" "results" {
  count = local.create_results_bucket

  bucket = aws_s3_bucket.results[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "results" {
  count = local.create_results_bucket

  bucket = aws_s3_bucket.results[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = local.results_kms_enabled ? "aws:kms" : "AES256"
      kms_master_key_id = local.results_kms_enabled ? var.results.kms_key_arns[0] : null
    }
    bucket_key_enabled = local.results_kms_enabled
  }
}

module "membership" {
  source = "../../../modules/membership"

  collaboration_id = module.collaboration.id
  name_prefix      = "${var.name_prefix}-creator"

  query_log_status   = var.logging.membership_query_log_status
  job_log_status     = var.logging.membership_job_log_status
  is_metrics_enabled = var.logging.metrics_enabled

  create_results_role = var.service_roles.results_create
  results_role_arn    = var.service_roles.results_arn
  results_role_name   = var.service_roles.results_name

  create_service_linked_role              = var.bootstrap.create_service_linked_role
  service_linked_role_propagation_seconds = var.bootstrap.service_linked_role_propagation_seconds

  # Same source as the assignment above, so they cannot disagree.
  payment_configuration = local.payment_creator

  results = local.results

  tags = local.tags
}

##############################################################################
# The creator's own contributed table
#
# Configured tables
#
# The Glue tables are a prerequisite: something else in your account owns them,
# and this only exposes them to the collaboration. Keeping the two apart is what
# lets a collaboration be destroyed without touching a data lake. If the catalog
# entries do not exist yet, modules/glue-data-source builds them in the shape
# Clean Rooms expects.
#
# Driven by var.configured_tables, so any number of tables can be registered.
# Several entries may name the same Glue table: a configured table carries
# exactly one analysis rule, so that is how one dataset gets exposed under more
# than one rule.
##############################################################################

module "table_access_role" {
  source = "../../../modules/table-access-role"
  count  = local.contribute_data

  create_role = var.service_roles.table_access_create
  role_arn    = var.service_roles.table_access_arn

  name          = coalesce(var.service_roles.table_access_name, "${var.name_prefix}-creator-table-access")
  database_name = var.database_name
  table_names   = local.glue_table_names
  data_prefixes = var.data_prefixes
  bucket_name   = var.bucket
  kms_key_arns  = var.kms_key_arns

  # The creator is its own query runner, so the exact ARN is available locally.
  allowed_membership_arns     = [module.membership.arn]
  query_runner_membership_ids = [module.membership.id]

  propagation_seconds = var.bootstrap.table_access_role_propagation_seconds

  tags = local.tags
}

module "configured_table" {
  source   = "../../../modules/configured-table"
  for_each = local.tables

  name        = "${var.name_prefix}-${each.key}"
  description = each.value.description

  allowed_columns           = each.value.allowed_columns
  analysis_method           = each.value.analysis_method
  selected_analysis_methods = each.value.selected_analysis_methods

  table_reference = {
    glue = {
      database_name = var.database_name
      table_name    = each.value.table_name
    }
  }

  aggregation_rule = each.value.aggregation_rule
  list_rule        = each.value.list_rule

  # allowed_analyses accepts a template name from var.analysis_templates and
  # swaps in its ARN, since a variable cannot reference a module output. Anything
  # that is not a template name (a literal ARN, or ANY_QUERY) passes through.
  custom_rule = each.value.custom_rule == null ? null : {
    allowed_analyses = [
      for a in each.value.custom_rule.allowed_analyses :
      try(module.analysis_template[a].arn, a)
    ]
    allowed_analysis_providers = each.value.custom_rule.allowed_analysis_providers == null ? null : [
      for a in each.value.custom_rule.allowed_analysis_providers :
      a == "SELF" ? local.account_self : a == "PARTNER" ? local.account_partner : a
    ]
    disallowed_output_columns    = each.value.custom_rule.disallowed_output_columns
    additional_analyses          = each.value.custom_rule.additional_analyses
    differential_privacy_columns = each.value.custom_rule.differential_privacy_columns
  }

  tags = local.tags
}

module "configured_table_association" {
  source   = "../../../modules/configured-table-association"
  for_each = local.tables

  # The map key is the table name query authors write in SQL.
  name        = each.key
  description = each.value.description

  membership_id       = module.membership.id
  configured_table_id = module.configured_table[each.key].id
  role_arn            = module.table_access_role[0].arn

  analysis_rule = {
    # Taken from the configured table so the two rule types cannot drift apart.
    type = module.configured_table[each.key].analysis_rule_type

    allowed_result_receivers    = coalesce(each.value.allowed_result_receivers, [data.aws_caller_identity.current.account_id])
    allowed_additional_analyses = each.value.allowed_additional_analyses
  }

  tags = local.tags
}

##############################################################################
# State moves
#
# The single-table modules became one for_each module. Without these, the
# address change would read as destroy-and-recreate rather than a rename.
# Safe to delete once every state has been applied past this point.
##############################################################################

# Preserves the existing resource across the rename to for_each.
moved {
  from = module.customers[0]
  to   = module.configured_table["customers"]
}

# Preserves the existing resource across the rename to for_each.
moved {
  from = module.customers_association[0]
  to   = module.configured_table_association["customers"]
}

##############################################################################
# Analysis templates
#
# Reusable, reviewable analyses authored by this membership. Two formats:
#
#   SQL           inline query text, optionally parameterised
#   PYSPARK_1_0   a .py entry point staged in S3
#
# With AGGREGATION or LIST rules a template is optional — the query runner can
# write ad-hoc SQL and the rule still constrains it. With a CUSTOM rule the
# template is the mechanism: only the ARNs named in allowed_analyses may run.
#
# Running a PYSPARK_1_0 template additionally needs CAN_RUN_JOB on the
# collaboration and analysis_method MULTIPLE (or DIRECT_JOB) on the table.
# Both are replacement-only changes, so decide before the first apply.
##############################################################################

# Artifact bucket, only when a PySpark template exists.
resource "aws_s3_bucket" "artifacts" {
  count = local.needs_artifacts

  bucket        = "${var.name_prefix}-artifacts-${data.aws_caller_identity.current.account_id}"
  force_destroy = var.force_destroy_artifacts
  tags          = local.tags
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  count = local.needs_artifacts

  bucket = aws_s3_bucket.artifacts[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "artifacts" {
  count = local.needs_artifacts

  bucket = aws_s3_bucket.artifacts[0].id

  # The job source is auditable evidence of what ran.
  versioning_configuration {
    status = "Enabled"
  }
}

module "artifact_upload" {
  source = "../../../modules/data-upload"
  count  = local.needs_artifacts

  bucket = aws_s3_bucket.artifacts[0].id
  prefix = local.artifact_prefix
  files  = var.analysis_artifacts
}

# Role Clean Rooms assumes to read the PySpark source.
data "aws_iam_policy_document" "artifacts_trust" {
  count = local.needs_artifacts

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["cleanrooms.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [module.membership.arn]
    }
  }
}

data "aws_iam_policy_document" "artifacts_read" {
  count = local.needs_artifacts

  statement {
    sid       = "ReadJobSource"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${aws_s3_bucket.artifacts[0].arn}/${local.artifact_key_prefix}*"]
  }

  statement {
    sid       = "InspectArtifactBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.artifacts[0].arn]
  }
}

resource "aws_iam_role" "artifacts" {
  count = local.needs_artifacts

  name               = "${var.name_prefix}-pyspark-artifacts"
  description        = "Lets AWS Clean Rooms read PySpark job source for ${var.name_prefix}"
  assume_role_policy = data.aws_iam_policy_document.artifacts_trust[0].json
  tags               = local.tags
}

resource "aws_iam_role_policy" "artifacts" {
  count = local.needs_artifacts

  name   = "read-job-source"
  role   = aws_iam_role.artifacts[0].id
  policy = data.aws_iam_policy_document.artifacts_read[0].json
}

module "analysis_template" {
  source   = "../../../modules/analysis-template"
  for_each = var.analysis_templates

  membership_id = module.membership.id

  # The map key is the template name. Letters, digits, underscores and spaces
  # only — the API rejects hyphens.
  name        = each.key
  description = each.value.description
  format      = each.value.format

  sql_text = each.value.format == "SQL" ? each.value.sql_text : null

  pyspark = each.value.format != "PYSPARK_1_0" ? null : {
    role_arn = aws_iam_role.artifacts[0].arn

    entry_point = {
      bucket = aws_s3_bucket.artifacts[0].id
      key    = "${local.artifact_key_prefix}${each.value.pyspark_entry_point}"
    }

    additional_artifacts = [
      for k in each.value.pyspark_additional_artifacts : {
        bucket = aws_s3_bucket.artifacts[0].id
        key    = "${local.artifact_key_prefix}${k}"
      }
    ]
  }

  parameters           = each.value.parameters
  error_message_detail = each.value.error_message_detail

  tags = local.tags

  depends_on = [module.artifact_upload]
}

# Preserves the results bucket across the change from a single resource to a
# counted one. Safe to delete once every state has been applied past this point.
moved {
  from = aws_s3_bucket.results
  to   = aws_s3_bucket.results[0]
}

moved {
  from = aws_s3_bucket_public_access_block.results
  to   = aws_s3_bucket_public_access_block.results[0]
}

moved {
  from = aws_s3_bucket_server_side_encryption_configuration.results
  to   = aws_s3_bucket_server_side_encryption_configuration.results[0]
}

##############################################################################
# Differential privacy budget
#
# A configured table with custom_rule.differential_privacy_columns set stays
# UNQUERYABLE until its owner also publishes a privacy budget template into the
# collaboration. One template covers every DP protected table this member
# contributes.
#
# The member who can receive results cannot use differential privacy on its own
# tables, so this normally belongs to a pure data provider.
##############################################################################

module "privacy_budget" {
  source = "../../../modules/privacy-budget-template"
  count  = var.privacy_budget.enabled ? 1 : 0

  membership_id       = module.membership.id
  privacy_budget_type = var.privacy_budget.privacy_budget_type

  # NONE rather than CALENDAR_MONTH when the same rows are queried repeatedly:
  # refreshing lets an analyst accumulate information about those rows period
  # after period.
  auto_refresh = var.privacy_budget.auto_refresh

  epsilon               = var.privacy_budget.epsilon
  users_noise_per_query = var.privacy_budget.users_noise_per_query

  tags = local.tags
}
