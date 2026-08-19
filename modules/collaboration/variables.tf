variable "name" {
  description = "Human readable name for the collaboration. Not unique."
  type        = string

  validation {
    condition     = length(var.name) >= 1 && length(var.name) <= 100
    error_message = "name must be between 1 and 100 characters."
  }
}

variable "description" {
  description = "Description of the collaboration, shown to every member."
  type        = string

  validation {
    condition     = length(var.description) >= 1 && length(var.description) <= 255
    error_message = "description must be between 1 and 255 characters."
  }
}

variable "creator_display_name" {
  description = "Display name for the account creating the collaboration."
  type        = string
}

variable "creator_member_abilities" {
  description = <<-EOT
    Abilities granted to the creator. Any of CAN_QUERY, CAN_RECEIVE_RESULTS,
    CAN_RUN_JOB. An empty list makes the creator a data contributor only.
  EOT
  type        = list(string)
  default     = ["CAN_QUERY", "CAN_RECEIVE_RESULTS"]

  validation {
    condition = alltrue([
      for a in var.creator_member_abilities :
      contains(["CAN_QUERY", "CAN_RECEIVE_RESULTS", "CAN_RUN_JOB"], a)
    ])
    error_message = "Abilities must be CAN_QUERY, CAN_RECEIVE_RESULTS or CAN_RUN_JOB."
  }
}

variable "creator_ml_member_abilities" {
  description = <<-EOT
    Clean Rooms ML abilities for the creator, e.g.
    ["CAN_RECEIVE_MODEL_OUTPUT", "CAN_RECEIVE_INFERENCE_OUTPUT"].
    Leave null when the collaboration does not use Clean Rooms ML.
  EOT
  type        = list(string)
  default     = null

  validation {
    condition = var.creator_ml_member_abilities == null || alltrue([
      for a in coalesce(var.creator_ml_member_abilities, []) :
      contains(["CAN_RECEIVE_MODEL_OUTPUT", "CAN_RECEIVE_INFERENCE_OUTPUT"], a)
    ])
    error_message = "ML abilities must be CAN_RECEIVE_MODEL_OUTPUT or CAN_RECEIVE_INFERENCE_OUTPUT."
  }
}

variable "creator_payment_configuration" {
  description = <<-EOT
    Which compute costs the creator is ELIGIBLE to pay. Each field defaults to
    the service default when left null (the querying member pays).

    This is a payer candidate list, not an allocation: the same cost centre may be
    true here and on a member at the same time, and then either may be billed —
    whoever runs the query by default, or another candidate named at submission
    with --query-compute-payer-account-id. No cost is ever split. So setting
    query_compute_is_responsible = true makes the creator eligible to fund queries
    run by other members; it does not by itself move the bill.
  EOT
  type = object({
    query_compute_is_responsible             = optional(bool)
    job_compute_is_responsible               = optional(bool)
    model_training_is_responsible            = optional(bool)
    model_inference_is_responsible           = optional(bool)
    synthetic_data_generation_is_responsible = optional(bool)
  })
  default = null
}

variable "members" {
  description = <<-EOT
    Invited members, excluding the creator. Immutable — changing this list
    replaces the collaboration. Maximum of 9.
  EOT
  type = list(object({
    account_id          = string
    display_name        = string
    member_abilities    = optional(list(string), [])
    ml_member_abilities = optional(list(string))
    payment_configuration = optional(object({
      query_compute_is_responsible             = optional(bool)
      job_compute_is_responsible               = optional(bool)
      model_training_is_responsible            = optional(bool)
      model_inference_is_responsible           = optional(bool)
      synthetic_data_generation_is_responsible = optional(bool)
    }))
  }))
  default = []

  validation {
    condition     = length(var.members) <= 9
    error_message = "A collaboration supports at most 9 invited members plus the creator."
  }

  validation {
    condition = alltrue([
      for m in var.members : can(regex("^[0-9]{12}$", m.account_id))
    ])
    error_message = "Each member account_id must be a 12 digit AWS account ID."
  }

  validation {
    condition = alltrue(flatten([
      for m in var.members : [
        for a in m.member_abilities :
        contains(["CAN_QUERY", "CAN_RECEIVE_RESULTS", "CAN_RUN_JOB"], a)
      ]
    ]))
    error_message = "Abilities must be CAN_QUERY, CAN_RECEIVE_RESULTS or CAN_RUN_JOB."
  }
}

variable "query_log_status" {
  description = "Whether SQL query logs are delivered to CloudWatch Logs."
  type        = string
  default     = "ENABLED"

  validation {
    condition     = contains(["ENABLED", "DISABLED"], var.query_log_status)
    error_message = "query_log_status must be ENABLED or DISABLED."
  }
}

variable "job_log_status" {
  description = "Whether PySpark job logs are delivered to CloudWatch Logs. Immutable."
  type        = string
  default     = null

  validation {
    condition     = var.job_log_status == null || contains(["ENABLED", "DISABLED"], coalesce(var.job_log_status, "ENABLED"))
    error_message = "job_log_status must be ENABLED or DISABLED."
  }
}

variable "is_metrics_enabled" {
  description = "Allow members to opt in to CloudWatch metrics for their queries."
  type        = bool
  default     = null
}

variable "analytics_engine" {
  description = <<-EOT
    Analytics engine for the collaboration. CLEAN_ROOMS_SQL was withdrawn on
    2025-07-16, so SPARK is the only forward looking choice.
  EOT
  type        = string
  default     = "SPARK"

  validation {
    condition     = var.analytics_engine == null || contains(["SPARK", "CLEAN_ROOMS_SQL"], coalesce(var.analytics_engine, "SPARK"))
    error_message = "analytics_engine must be SPARK or CLEAN_ROOMS_SQL."
  }
}

variable "allowed_result_regions" {
  description = "Regions in which query results may be written. Null means no restriction."
  type        = set(string)
  default     = null
}

variable "auto_approved_change_types" {
  description = <<-EOT
    Collaboration change request types that are approved automatically instead
    of requiring member sign off.
  EOT
  type        = set(string)
  default     = null
}

variable "data_encryption_metadata" {
  description = <<-EOT
    Cryptographic Computing for Clean Rooms (C3R) settings. Set this only when
    members encrypt their data client side before it reaches Clean Rooms.
  EOT
  type = object({
    allow_cleartext                             = bool
    allow_duplicates                            = bool
    allow_joins_on_columns_with_different_names = bool
    preserve_nulls                              = bool
  })
  default = null
}

variable "tags" {
  description = "Tags applied to the collaboration."
  type        = map(string)
  default     = {}
}
