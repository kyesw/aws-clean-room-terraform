##############################################################################
# ID mapping, phase 1: this account's ID namespace.
#
# Registers this party's identity graph with AWS Entity Resolution and associates
# it to the collaboration, so the other party's IDs can later be translated into
# this one's — or vice versa — without either side revealing its ID space.
#
# WHY THIS IS NOT IN examples/collaboration/creator
#
# Almost none of it shares the collaboration's lifecycle. Of the resources below,
# only the *association* is collaboration-scoped — its ARN is
# membership/<id>/idnamespaceassociation/<id>, so it dies with the membership.
# The rest are account-level Entity Resolution assets:
#
#   schema mapping      account-level
#   ID namespace        account-level
#   matching workflow   account-level, TARGET only, and has to be RUN once
#   service role        account-level
#
# Kept in the collaboration root, `terraform destroy` on the collaboration took
# all of that with it — verified, not hypothetical — and rebuilding a matching
# workflow means populating it again. Same coupling the data/ roots exist to avoid.
#
# It also isolates blast radius: a failure creating the Entity Resolution role used
# to make the member's *collaboration* root two-pass, which meant an optional
# feature could break a mandatory one.
#
# ORDER
#
#   1. examples/collaboration/creator     the collaboration and membership
#   2. examples/collaboration/member      the other side joins
#   3. HERE, and ../member                one namespace per side, in parallel
#   4. ../mapping                         the workflow spanning both, applied last
#
# Step 3 needs a membership_id from step 1, which is why this is not step 1 —
# but nothing here needs the OTHER party's namespace. That is what keeps this
# single-pass and ../mapping separate.
##############################################################################

locals {
  tags = merge(var.tags, { Project = var.name_prefix })
}

module "id_namespace" {
  source = "../../../modules/id-namespace-association"

  name          = coalesce(var.namespace_name, "${var.name_prefix}-creator-ids")
  description   = var.namespace_description
  membership_id = var.membership_id

  # SOURCE contributes the IDs to be translated, TARGET the IDs they become. A
  # collaboration needs exactly one of each, so the two sides must not match.
  id_namespace_type = var.namespace_type

  # The identity graph: one row per person with the identifiers you hold for them.
  # Deliberately a different database from the analytics tables, so the table
  # access role used for queries never touches it.
  database_name = var.identity_database_name
  table_name    = var.identity_table_name
  bucket_name   = var.identity_bucket
  kms_key_arns  = var.identity_kms_key_arns

  mapped_input_fields = [
    {
      field_name = var.unique_id_column
      type       = "UNIQUE_ID"
    },
    {
      field_name = var.match_column
      type       = var.match_type
      match_key  = var.match_key

      # The column already holds a digest, so Entity Resolution must not normalise
      # or re-hash it.
      hashed = var.hashed
    },
  ]

  id_mapping_workflow_properties = {
    id_mapping_type = "RULE_BASED"

    rule_based = {
      attribute_matching_model = "MANY_TO_MANY"
      record_matching_models   = ["MANY_SOURCE_TO_ONE_TARGET"]

      # Both sides must declare the SAME set. The mapping workflow in ../mapping
      # picks ONE ruleDefinitionType, and if either namespace does not offer it the
      # populate fails with "Invalid ruleDefinitionType <x> in IdMapping
      # RuleBasedConfig". Declaring both makes either choice valid.
      rule_definition_types = var.rule_definition_types

      rules = [{
        rule_name     = var.match_key
        matching_keys = [var.match_key]
      }]
    }
  }

  # Let Clean Rooms write the cross-account resource policies on the namespace
  # rather than managing them by hand. ../mapping depends on these existing.
  manage_resource_policies = true

  allow_use_as_dimension_column = var.allow_use_as_dimension_column

  # Entity Resolution validates the service role the instant it is handed one, and
  # IAM is eventually consistent. Without this a TARGET namespace fails its first
  # apply with a bare AccessDenied on CreateMatchingWorkflow.
  propagation_seconds = var.propagation_seconds

  tags = local.tags
}
