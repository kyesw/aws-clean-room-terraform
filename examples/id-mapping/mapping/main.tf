##############################################################################
# ID mapping — the join across two ID spaces.
#
# Applied THIRD, after both sides have applied their collaboration root. It
# exists as its own root for one reason: everything here needs an ID namespace
# from the OTHER account, so it cannot be planned until that account has
# applied. Keeping it separate is what lets every other root stay single-pass.
#
#   1. creator/   collaboration, membership, SOURCE namespace + association
#   2. member/    membership, TARGET namespace + matching workflow + association
#   3. here       the Entity Resolution mapping workflow over the pair, and the
#                 Clean Rooms ID mapping table queries actually reference
#
# Applied by the member who can query, in that account: the mapping table hangs
# off that member's membership. The TARGET namespace is only referenced by ARN,
# so this root never holds the other party's credentials. The cross-account read
# is permitted by the resource policies Clean Rooms wrote on both namespaces when
# the associations were created with manage_resource_policies = true.
#
# Get its inputs from the two collaboration roots:
#   cd ../creator && terraform output -raw id_mapping_tfvars
#   cd ../member  && terraform output -raw id_namespace_arn
##############################################################################

locals {
  tags = merge(var.tags, { Project = var.name_prefix })

  # Reads variables only, so it is known during plan and safe to drive count.
  create_workflow = var.create_workflow ? 1 : 0

  output_s3_path = "s3://${var.output_bucket}/${trim(var.output_s3_prefix, "/")}/"
}

##############################################################################
# The Entity Resolution ID mapping workflow
#
# Computes the correspondence between the two ID spaces. Creating it does not run
# it — a mapping job populates the table afterwards, and that is a runtime
# operation with no Terraform representation. See the outputs.
##############################################################################

module "id_mapping_workflow" {
  source = "../../../modules/id-mapping-workflow"
  count  = local.create_workflow

  name = "${var.name_prefix}-idmap"

  source_namespace_arn = var.source_namespace_arn
  target_namespace_arn = var.target_namespace_arn

  # The job writes resolved ID pairs here.
  output_bucket  = var.output_bucket
  output_s3_path = local.output_s3_path
  kms_key_arns   = var.kms_key_arns

  # Must be offered by BOTH namespaces' rule_definition_types, or the workflow
  # fails with "Invalid ruleDefinitionType <x> in IdMapping RuleBasedConfig".
  rule_definition_type     = var.rule_definition_type
  attribute_matching_model = var.attribute_matching_model
  record_matching_model    = var.record_matching_model

  match_keys = var.match_keys

  propagation_seconds = var.propagation_seconds

  tags = local.tags
}

##############################################################################
# The Clean Rooms ID mapping table
#
# What queries reference to translate one party's IDs into the other's. Belongs
# to the querying membership, which is why this root is applied by the member who
# can query.
##############################################################################

module "id_mapping_table" {
  source = "../../../modules/id-mapping-table"

  name        = coalesce(var.mapping_table_name, "${var.name_prefix}-id-mapping")
  description = "Translates one party's IDs into the other's"

  membership_id = var.membership_id

  # The workflow built above, or one you created yourself.
  input_reference_arn = var.create_workflow ? module.id_mapping_workflow[0].arn : var.workflow_arn

  manage_resource_policies = true

  tags = local.tags
}
