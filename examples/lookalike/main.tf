##############################################################################
# Clean Rooms ML — lookalike modelling.
#
# Its own root, and deliberately NOT part of examples/collaboration/, because it
# does not share the collaboration's lifecycle:
#
#   * nothing here references a collaboration or a membership — compare the
#     variables with the other roots' and note what is absent
#   * one trained model can be configured several ways and associated to several
#     collaborations, so it outlives any one of them
#   * the model is retrained on its own cadence (AWS suggests weekly), which has
#     nothing to do with collaboration changes
#
# Kept inside the creator root, a `terraform destroy` of the collaboration would
# take the training dataset with it — and with it the ability to retrain — while
# the trained model, which Terraform does not manage, survived. That is the same
# coupling the data/ roots exist to avoid.
#
# WHAT THIS ROOT DOES, AND WHERE IT STOPS
#
# Only the training dataset has a CloudFormation resource type, so only the
# training dataset is Terraform. Training the model, configuring it, and
# associating it into a collaboration are AWS CLI operations — see the
# next_steps output, which prints them with the ARNs filled in.
#
#   1. register the population        <- this root
#   2. create-audience-model          CLI, hours
#   3. create-configured-audience-model               CLI
#   4. create-configured-audience-model-association   CLI  <- first exposure
#   5. start-audience-generation-job  CLI, run by the SEED party
#
# Steps 1-3 are private to this account. The partner sees nothing until step 4,
# so the model can be inspected before any decision to share it.
##############################################################################

locals {
  tags = merge(var.tags, { Project = var.name_prefix })
}

module "ml_training_dataset" {
  source = "../../modules/ml-training-dataset"

  name        = coalesce(var.training_dataset_name, "${var.name_prefix}-training")
  description = coalesce(var.training_dataset_description, "Lookalike training population owned by ${var.name_prefix}")

  create_role = var.create_role
  role_arn    = var.role_arn

  # The Glue database, bucket and key are this account's own. There is no way to
  # point at another account's table: CreateAudienceModel resolves the training
  # dataset within the caller's account, which is what makes "trains only on my
  # data" a structural guarantee rather than a policy choice.
  database_name = var.database_name
  bucket_name   = var.bucket
  kms_key_arns  = var.kms_key_arns

  datasets = [{
    type       = "INTERACTIONS"
    table_name = var.table_name
    schema     = var.schema
  }]

  propagation_seconds = var.propagation_seconds

  tags = local.tags
}
