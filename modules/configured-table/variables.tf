variable "name" {
  description = "Name of the configured table."
  type        = string
}

variable "description" {
  description = "Description of the configured table."
  type        = string
  default     = null
}

variable "allowed_columns" {
  description = <<-EOT
    Columns of the underlying table that may be used in the collaboration.
    Anything omitted here is unreachable, even by a custom analysis rule.
  EOT
  type        = list(string)

  validation {
    condition     = length(var.allowed_columns) >= 1 && length(var.allowed_columns) <= 128
    error_message = "allowed_columns must contain between 1 and 128 columns."
  }
}

variable "analysis_method" {
  description = <<-EOT
    DIRECT_QUERY for SQL, DIRECT_JOB for PySpark jobs, MULTIPLE for both.
  EOT
  type        = string
  default     = "DIRECT_QUERY"

  validation {
    condition     = contains(["DIRECT_QUERY", "DIRECT_JOB", "MULTIPLE"], var.analysis_method)
    error_message = "analysis_method must be DIRECT_QUERY, DIRECT_JOB or MULTIPLE."
  }
}

variable "selected_analysis_methods" {
  description = <<-EOT
    Which of the methods are actually enabled. Set to
    ["DIRECT_QUERY", "DIRECT_JOB"] when analysis_method is MULTIPLE.
  EOT
  type        = list(string)
  default     = null
}

variable "table_reference" {
  description = <<-EOT
    The underlying table. Set exactly one of glue, athena or snowflake.
  EOT
  type = object({
    glue = optional(object({
      database_name = string
      table_name    = string
      region        = optional(string)
    }))

    athena = optional(object({
      catalog_name    = string
      database_name   = string
      table_name      = string
      work_group      = string
      output_location = optional(string)
      region          = optional(string)
    }))

    snowflake = optional(object({
      account_identifier = string
      database_name      = string
      schema_name        = string
      secret_arn         = string
      table_name         = string
      table_schema = list(object({
        column_name = string
        column_type = string
      }))
    }))
  })

  validation {
    condition = 1 == length([
      for r in [var.table_reference.glue, var.table_reference.athena, var.table_reference.snowflake] :
      r if r != null
    ])
    error_message = "Set exactly one of table_reference.glue, .athena or .snowflake."
  }
}

# --- Analysis rules ---------------------------------------------------------

variable "aggregation_rule" {
  description = <<-EOT
    Aggregation analysis rule: allows only aggregate results, subject to
    per-column minimum row thresholds. Mutually exclusive with list_rule and
    custom_rule.
  EOT
  type = object({
    # Which columns may be aggregated and with which function
    # (COUNT, COUNT_DISTINCT, SUM, SUM_DISTINCT, AVG).
    aggregate_columns = list(object({
      column_names = list(string)
      function     = string
    }))

    join_columns = list(string)

    # QUERY_RUNNER means every query must join this table against the query
    # runner's own table. Null allows queries that do not join.
    join_required          = optional(string)
    allowed_join_operators = optional(list(string))

    # Columns usable in SELECT, GROUP BY, ORDER BY and WHERE.
    dimension_columns = optional(list(string), [])

    # Must be non-empty: ScalarFunctions is a required key in the CloudFormation
    # schema, and awscc omits empty lists entirely, so [] fails at apply with
    # "required key [ScalarFunctions] not found". Name at least one function even
    # if queries will not use it.
    scalar_functions = optional(list(string), [])

    # The privacy guardrail: rows whose aggregate falls below `minimum` are
    # dropped from the result. type is always COUNT_DISTINCT today.
    output_constraints = list(object({
      column_name = string
      minimum     = number
      type        = optional(string, "COUNT_DISTINCT")
    }))

    # ALLOWED, REQUIRED or NOT_ALLOWED — governs whether the output of a query
    # on this table can feed a further analysis such as an ML input channel.
    additional_analyses = optional(string)
  })
  default = null

  validation {
    condition = var.aggregation_rule == null || alltrue([
      for c in var.aggregation_rule.aggregate_columns :
      contains(["COUNT", "COUNT_DISTINCT", "SUM", "SUM_DISTINCT", "AVG"], c.function)
    ])
    error_message = "Aggregate function must be COUNT, COUNT_DISTINCT, SUM, SUM_DISTINCT or AVG."
  }

  validation {
    condition = var.aggregation_rule == null || alltrue([
      for o in var.aggregation_rule.output_constraints : o.minimum >= 2
    ])
    error_message = "Output constraint minimum must be at least 2 to provide any protection."
  }

  validation {
    condition     = var.aggregation_rule == null || length(var.aggregation_rule.scalar_functions) > 0
    error_message = "aggregation_rule.scalar_functions must name at least one function: the API requires the key, and an empty list is dropped before it is sent."
  }
}

variable "list_rule" {
  description = <<-EOT
    List analysis rule: allows row level output of the overlap between this
    table and the query runner's table. Mutually exclusive with the others.
  EOT
  type = object({
    join_columns           = list(string)
    list_columns           = optional(list(string), [])
    allowed_join_operators = optional(list(string))
    additional_analyses    = optional(string)
  })
  default = null
}

variable "custom_rule" {
  description = <<-EOT
    Custom analysis rule: allows arbitrary SQL or PySpark, but only from
    approved analysis templates (or from ANY_QUERY, which removes the review
    step). This is also the only rule type that supports differential privacy.
  EOT
  type = object({
    # Analysis template ARNs, or the single element ["ANY_QUERY"].
    allowed_analyses = list(string)

    # Accounts allowed to author the templates above. Required unless
    # allowed_analyses is ANY_QUERY.
    allowed_analysis_providers = optional(list(string))

    disallowed_output_columns = optional(list(string))
    additional_analyses       = optional(string)

    # Name of the column that uniquely identifies a user. Setting it turns on
    # differential privacy, which then requires a privacy budget template in
    # the collaboration before the table is queryable.
    differential_privacy_columns = optional(list(string), [])
  })
  default = null

  validation {
    condition     = var.custom_rule == null || length(var.custom_rule.differential_privacy_columns) <= 1
    error_message = "Differential privacy supports a single user identifier column."
  }

  # The API forbids pairing named template ARNs with allowed_analysis_providers:
  # providers are meaningful only with a wildcard (ANY_QUERY / ANY_JOB), which
  # means "any analysis from these accounts". Named analyses are self-approving.
  validation {
    condition = (
      var.custom_rule == null ||
      try(length(var.custom_rule.allowed_analysis_providers), 0) == 0 ||
      alltrue([for a in var.custom_rule.allowed_analyses : contains(["ANY_QUERY", "ANY_JOB"], a)])
    )
    error_message = "custom_rule: allowed_analysis_providers may be set only when allowed_analyses is a wildcard (ANY_QUERY / ANY_JOB). To approve specific templates, list their names/ARNs and omit allowed_analysis_providers."
  }
}

variable "tags" {
  description = "Tags applied to the configured table."
  type        = map(string)
  default     = {}
}
