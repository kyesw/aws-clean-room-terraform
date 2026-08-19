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
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.90"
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

  create_role   = var.create_role
  role_arn      = local.create_role ? aws_iam_role.entity_resolution[0].arn : var.role_arn
  schema_name   = var.create_schema_mapping ? awscc_entityresolution_schema_mapping.this[0].schema_name : var.schema_name
  namespace_arn = var.create_id_namespace ? awscc_entityresolution_id_namespace.this[0].id_namespace_arn : var.id_namespace_arn

  glue_table_arn = "arn:${local.partition}:glue:${local.region}:${local.account_id}:table/${var.database_name}/${var.table_name}"

  schema_arn = var.create_schema_mapping ? awscc_entityresolution_schema_mapping.this[0].schema_arn : var.schema_arn

  # The two namespace types take DIFFERENT input sources, which neither the
  # CloudFormation schema nor the API reference states — both claim either a Glue
  # table or a matching workflow is acceptable for both types.
  #
  #   SOURCE  a Glue table: these are the raw IDs to be translated.
  #   TARGET  a matching workflow ARN. The target ID space has to be resolved to
  #           one canonical ID per person first, otherwise a source ID could map
  #           to two different target IDs for the same human.
  #
  # Supplying a Glue table for TARGET fails with:
  #   inputSourceArn(...) in IdNamespaceInputSourceConfig is not valid.
  needs_matching_workflow = var.id_namespace_type == "TARGET"

  namespace_input_arn = local.needs_matching_workflow ? awscc_entityresolution_matching_workflow.this[0].workflow_arn : local.glue_table_arn

  matching_output_s3_path = coalesce(var.matching_output_s3_path, "s3://${var.bucket_name}/entityresolution-output/")

  # The matching workflow needs the same columns the schema mapping declares, so
  # derive them rather than asking for them twice.
  unique_id_field = one([for f in var.mapped_input_fields : f if f.type == "UNIQUE_ID"])
  match_field     = one([for f in var.mapped_input_fields : f if f.match_key != null])

  cfn_properties = merge(
    {
      Name                 = var.name
      MembershipIdentifier = var.membership_id

      InputReferenceConfig = {
        InputReferenceArn = local.namespace_arn

        # true lets Clean Rooms write the resource policies on the ID namespace
        # for you. Set false only if you manage them yourself, e.g. with
        # awscc_entityresolution_policy_statement.
        ManageResourcePolicies = var.manage_resource_policies
      }

      IdMappingConfig = {
        AllowUseAsDimensionColumn = var.allow_use_as_dimension_column
      }
    },
    var.description == null ? {} : { Description = var.description },
    length(var.tags) == 0 ? {} : {
      Tags = [for k, v in var.tags : { Key = k, Value = v }]
    },
  )
}

# ---------------------------------------------------------------------------
# Service role AWS Entity Resolution uses to read the ID data
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "trust" {
  count = local.create_role ? 1 : 0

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
  count = local.create_role ? 1 : 0

  statement {
    sid    = "ReadGlueMetadata"
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetTable",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:BatchGetPartition",
      "glue:GetSchema",
      "glue:GetSchemaVersion",
    ]
    resources = [
      "arn:${local.partition}:glue:${local.region}:${local.account_id}:catalog",
      "arn:${local.partition}:glue:${local.region}:${local.account_id}:database/${var.database_name}",
      local.glue_table_arn,
    ]
  }

  statement {
    sid       = "ReadIdData"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["arn:${local.partition}:s3:::${var.bucket_name}/*"]
  }

  statement {
    sid    = "InspectBucket"
    effect = "Allow"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
    ]
    resources = ["arn:${local.partition}:s3:::${var.bucket_name}"]
  }

  # A matching workflow writes its resolved records back to S3, so a TARGET
  # namespace needs write access as well as read.
  dynamic "statement" {
    for_each = local.needs_matching_workflow ? [1] : []

    content {
      sid    = "WriteMatchingOutput"
      effect = "Allow"
      actions = [
        "s3:PutObject",
        "s3:AbortMultipartUpload",
      ]
      resources = ["arn:${local.partition}:s3:::${var.bucket_name}/*"]
    }
  }

  dynamic "statement" {
    for_each = length(var.kms_key_arns) > 0 ? [1] : []

    content {
      sid    = "UseDataKey"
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

resource "aws_iam_role" "entity_resolution" {
  count = local.create_role ? 1 : 0

  name               = "${var.name}-entity-resolution"
  description        = "Lets AWS Entity Resolution read ID data for Clean Rooms ID mapping"
  assume_role_policy = data.aws_iam_policy_document.trust[0].json
  tags               = var.tags
}

resource "aws_iam_role_policy" "entity_resolution" {
  count = local.create_role ? 1 : 0

  name   = "id-data-access"
  role   = aws_iam_role.entity_resolution[0].id
  policy = data.aws_iam_policy_document.access[0].json
}

# Entity Resolution validates this role the instant it is handed one, and IAM has
# not necessarily propagated by then. depends_on is not enough: it orders the calls
# but does not wait, so CreateMatchingWorkflow fails with a bare
#
#   AccessDenied
#
# carrying no explanation, and an identical re-apply seconds later succeeds. This is
# what made the member root two-pass whenever a TARGET namespace was created from
# scratch — the failure only appears on the run that also creates the role.
#
# Same shape as the waits in modules/table-access-role, modules/membership,
# modules/ml-training-dataset and modules/id-mapping-workflow.
resource "time_sleep" "propagation" {
  count = local.create_role ? 1 : 0

  depends_on = [
    aws_iam_role.entity_resolution,
    aws_iam_role_policy.entity_resolution,
  ]

  create_duration = "${var.propagation_seconds}s"
}

# ---------------------------------------------------------------------------
# AWS Entity Resolution: schema mapping and ID namespace
# ---------------------------------------------------------------------------
resource "awscc_entityresolution_schema_mapping" "this" {
  count = var.create_schema_mapping ? 1 : 0

  schema_name = coalesce(var.schema_name, replace(var.name, "-", "_"))
  description = "ID schema for Clean Rooms ID mapping (${var.name})"

  mapped_input_fields = [for f in var.mapped_input_fields : {
    field_name = f.field_name
    type       = f.type
    group_name = f.group_name
    match_key  = f.match_key
    sub_type   = f.sub_type
    hashed     = f.hashed
  }]
}

# Only for TARGET. Resolves this party's own records to one canonical ID per
# person, which is what a source ID can then map onto.
resource "awscc_entityresolution_matching_workflow" "this" {
  count = local.needs_matching_workflow ? 1 : 0

  workflow_name = "${replace(var.name, "-", "_")}_matching"
  description   = "Canonicalises ${var.name} records before they are mapped onto"

  role_arn = local.role_arn

  input_source_config = [{
    input_source_arn = local.glue_table_arn
    schema_arn       = local.schema_arn

    # The match column already holds a digest, so normalisation would corrupt it.
    apply_normalization = false
  }]

  resolution_techniques = {
    resolution_type = "RULE_MATCHING"

    rule_based_properties = {
      attribute_matching_model = "MANY_TO_MANY"
      match_purpose            = var.match_purpose

      rules = [{
        rule_name     = local.match_field.match_key
        matching_keys = [local.match_field.match_key]
      }]
    }
  }

  output_source_config = [{
    output_s3_path      = local.matching_output_s3_path
    apply_normalization = false

    output = [
      {
        name   = local.unique_id_field.field_name
        hashed = false
      },
      {
        name   = local.match_field.field_name
        hashed = coalesce(local.match_field.hashed, false)
      },
    ]
  }]

  depends_on = [
    aws_iam_role_policy.entity_resolution,
    time_sleep.propagation,
  ]
}

resource "awscc_entityresolution_id_namespace" "this" {
  count = var.create_id_namespace ? 1 : 0

  id_namespace_name = var.name
  description       = var.description

  # SOURCE contributes the IDs to be translated; TARGET holds the IDs they are
  # translated into. A collaboration needs one of each.
  type     = var.id_namespace_type
  role_arn = local.role_arn

  # A Glue table for SOURCE, the matching workflow for TARGET.
  input_source_config = [{
    input_source_arn = local.namespace_input_arn
    schema_name      = local.schema_name
  }]

  id_mapping_workflow_properties = var.id_mapping_workflow_properties == null ? null : [{
    id_mapping_type = var.id_mapping_workflow_properties.id_mapping_type

    rule_based_properties = var.id_mapping_workflow_properties.rule_based == null ? null : {
      attribute_matching_model = var.id_mapping_workflow_properties.rule_based.attribute_matching_model
      record_matching_models   = var.id_mapping_workflow_properties.rule_based.record_matching_models
      rule_definition_types    = var.id_mapping_workflow_properties.rule_based.rule_definition_types

      rules = [for r in var.id_mapping_workflow_properties.rule_based.rules : {
        rule_name     = r.rule_name
        matching_keys = r.matching_keys
      }]
    }

    provider_properties = var.id_mapping_workflow_properties.provider == null ? null : {
      provider_service_arn   = var.id_mapping_workflow_properties.provider.provider_service_arn
      provider_configuration = var.id_mapping_workflow_properties.provider.provider_configuration
    }
  }]

  depends_on = [
    aws_iam_role_policy.entity_resolution,
    time_sleep.propagation,
  ]
}

# Optional explicit resource policy. Unnecessary when
# manage_resource_policies = true on the association below.
resource "awscc_entityresolution_policy_statement" "cleanrooms" {
  count = var.create_policy_statement ? 1 : 0

  arn          = local.namespace_arn
  statement_id = "AllowCleanRoomsCollaboration"
  effect       = "Allow"
  action       = var.policy_statement_actions
  principal    = var.policy_statement_principals
  condition    = var.policy_statement_condition
}

# ---------------------------------------------------------------------------
# ID namespace association
#
# AWS::CleanRooms::IdNamespaceAssociation is the one Clean Rooms CloudFormation
# resource type the awscc provider does not yet expose, so it is created through
# a single-resource CloudFormation stack. Everything else in this project is
# native Terraform.
# ---------------------------------------------------------------------------
resource "aws_cloudformation_stack" "association" {
  name = "${var.name}-id-namespace-association"

  template_body = jsonencode({
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Clean Rooms ID namespace association for ${var.name}"

    Resources = {
      IdNamespaceAssociation = {
        Type       = "AWS::CleanRooms::IdNamespaceAssociation"
        Properties = local.cfn_properties
      }
    }

    Outputs = {
      Arn = {
        Value = { "Fn::GetAtt" = ["IdNamespaceAssociation", "Arn"] }
      }
      Identifier = {
        Value = { "Fn::GetAtt" = ["IdNamespaceAssociation", "IdNamespaceAssociationIdentifier"] }
      }
      CollaborationArn = {
        Value = { "Fn::GetAtt" = ["IdNamespaceAssociation", "CollaborationArn"] }
      }
    }
  })

  tags = var.tags

  depends_on = [awscc_entityresolution_policy_statement.cleanrooms]
}
