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
  # The association analysis rule is the second of the two layers guarding a
  # table. Its type must match the type of the rule on the configured table.
  rule = var.analysis_rule == null ? null : {
    allowed_additional_analyses = var.analysis_rule.allowed_additional_analyses
    allowed_result_receivers    = var.analysis_rule.allowed_result_receivers
  }

  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

resource "awscc_cleanrooms_configured_table_association" "this" {
  name        = var.name
  description = var.description

  membership_identifier       = var.membership_id
  configured_table_identifier = var.configured_table_id

  # Clean Rooms assumes this role to read the underlying data whenever another
  # member queries the table.
  role_arn = var.role_arn

  configured_table_association_analysis_rules = local.rule == null ? null : [{
    type = var.analysis_rule.type
    policy = {
      v1 = {
        aggregation = var.analysis_rule.type == "AGGREGATION" ? local.rule : null
        list        = var.analysis_rule.type == "LIST" ? local.rule : null
        custom      = var.analysis_rule.type == "CUSTOM" ? local.rule : null
      }
    }
  }]

  tags = local.tags
}
