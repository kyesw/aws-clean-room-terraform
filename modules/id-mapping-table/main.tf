terraform {
  required_version = ">= 1.6"
  required_providers {
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.90"
    }
  }
}

locals {
  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

# Created by the member who can query, after both parties have associated their
# ID namespaces. input_reference_arn points at the Entity Resolution ID mapping
# workflow that Clean Rooms derives from those two associations, so this
# resource is normally applied in a second pass once that ARN exists.
resource "awscc_cleanrooms_id_mapping_table" "this" {
  name        = var.name
  description = var.description

  membership_identifier = var.membership_id

  input_reference_config = {
    input_reference_arn      = var.input_reference_arn
    manage_resource_policies = var.manage_resource_policies
  }

  kms_key_arn = var.kms_key_arn

  tags = local.tags
}
