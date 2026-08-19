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
  rule_type = (
    var.aggregation_rule != null ? "AGGREGATION" :
    var.list_rule != null ? "LIST" :
    var.custom_rule != null ? "CUSTOM" :
    null
  )

  aggregation = var.aggregation_rule == null ? null : {
    aggregate_columns = [for c in var.aggregation_rule.aggregate_columns : {
      column_names = c.column_names
      function     = c.function
    }]
    join_columns           = var.aggregation_rule.join_columns
    join_required          = var.aggregation_rule.join_required
    allowed_join_operators = var.aggregation_rule.allowed_join_operators
    dimension_columns      = var.aggregation_rule.dimension_columns
    scalar_functions       = var.aggregation_rule.scalar_functions
    output_constraints = [for o in var.aggregation_rule.output_constraints : {
      column_name = o.column_name
      minimum     = o.minimum
      type        = o.type
    }]
    additional_analyses = var.aggregation_rule.additional_analyses
  }

  list = var.list_rule == null ? null : {
    join_columns           = var.list_rule.join_columns
    list_columns           = var.list_rule.list_columns
    allowed_join_operators = var.list_rule.allowed_join_operators
    additional_analyses    = var.list_rule.additional_analyses
  }

  custom = var.custom_rule == null ? null : {
    allowed_analyses           = var.custom_rule.allowed_analyses
    allowed_analysis_providers = var.custom_rule.allowed_analysis_providers
    disallowed_output_columns  = var.custom_rule.disallowed_output_columns
    additional_analyses        = var.custom_rule.additional_analyses

    # Turning this on is what makes the table eligible for a differential
    # privacy budget. The named column must uniquely identify a user; noise is
    # calibrated to hide any single user's contribution.
    differential_privacy = length(var.custom_rule.differential_privacy_columns) == 0 ? null : {
      columns = [for c in var.custom_rule.differential_privacy_columns : { name = c }]
    }
  }

  tags = length(var.tags) > 0 ? [for k, v in var.tags : { key = k, value = v }] : null
}

resource "awscc_cleanrooms_configured_table" "this" {
  name        = var.name
  description = var.description

  # Columns outside this list are invisible to the collaboration, no matter what
  # the analysis rule says.
  allowed_columns = var.allowed_columns

  analysis_method           = var.analysis_method
  selected_analysis_methods = var.selected_analysis_methods

  table_reference = {
    glue = var.table_reference.glue == null ? null : {
      database_name = var.table_reference.glue.database_name
      table_name    = var.table_reference.glue.table_name
      region        = var.table_reference.glue.region
    }

    athena = var.table_reference.athena == null ? null : {
      catalog_name    = var.table_reference.athena.catalog_name
      database_name   = var.table_reference.athena.database_name
      table_name      = var.table_reference.athena.table_name
      work_group      = var.table_reference.athena.work_group
      output_location = var.table_reference.athena.output_location
      region          = var.table_reference.athena.region
    }

    snowflake = var.table_reference.snowflake == null ? null : {
      account_identifier = var.table_reference.snowflake.account_identifier
      database_name      = var.table_reference.snowflake.database_name
      schema_name        = var.table_reference.snowflake.schema_name
      secret_arn         = var.table_reference.snowflake.secret_arn
      table_name         = var.table_reference.snowflake.table_name
      table_schema = {
        v1 = [for c in var.table_reference.snowflake.table_schema : {
          column_name = c.column_name
          column_type = c.column_type
        }]
      }
    }
  }

  # The API accepts at most one analysis rule per configured table. Create a
  # second configured table over the same Glue table to expose it under
  # different rules.
  analysis_rules = local.rule_type == null ? null : [{
    type = local.rule_type
    policy = {
      v1 = {
        aggregation = local.aggregation
        list        = local.list
        custom      = local.custom
      }
    }
  }]

  tags = local.tags
}
