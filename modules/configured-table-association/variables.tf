variable "name" {
  description = "Name of the association. This is the table name query authors write in SQL."
  type        = string
}

variable "description" {
  description = "Description of the association."
  type        = string
  default     = null
}

variable "membership_id" {
  description = "Membership under which the table is associated."
  type        = string
}

variable "configured_table_id" {
  description = "Identifier of the configured table being associated."
  type        = string
}

variable "role_arn" {
  description = <<-EOT
    Service role Clean Rooms assumes to read the underlying data. Create it with
    modules/table-access-role, scoped to the memberships that will query.
  EOT
  type        = string
}

variable "analysis_rule" {
  description = <<-EOT
    Collaboration specific controls layered on top of the configured table's own
    analysis rule. Until this is set, the table shows as "Not ready" in the
    console and cannot be queried.

    type must match the configured table's analysis rule type.

    allowed_result_receivers restricts which members may receive results derived
    from this table; an empty list means any member who can receive results.

    allowed_additional_analyses lists the analysis template ARNs (or ANY_QUERY)
    that may consume this table's output as an input to a further analysis.
  EOT
  type = object({
    type                        = string
    allowed_result_receivers    = optional(list(string))
    allowed_additional_analyses = optional(list(string))
  })
  default = null

  validation {
    condition = var.analysis_rule == null || contains(
      ["AGGREGATION", "LIST", "CUSTOM"], coalesce(try(var.analysis_rule.type, null), "AGGREGATION")
    )
    error_message = "analysis_rule.type must be AGGREGATION, LIST or CUSTOM."
  }
}

variable "tags" {
  description = "Tags applied to the association."
  type        = map(string)
  default     = {}
}
