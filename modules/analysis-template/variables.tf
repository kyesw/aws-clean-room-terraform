variable "membership_id" {
  description = "Membership that owns (authors) the template."
  type        = string
}

variable "name" {
  description = <<-EOT
    Template name. The API only accepts letters, digits, underscores and spaces
    — hyphens are rejected.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9_][a-zA-Z0-9_ ]*$", var.name))
    error_message = "name may contain only letters, digits, underscores and spaces."
  }
}

variable "description" {
  description = "Description shown to data providers reviewing the template."
  type        = string
  default     = null
}

variable "format" {
  description = "SQL for a SQL template, PYSPARK_1_0 for a PySpark job."
  type        = string
  default     = "SQL"

  validation {
    condition     = contains(["SQL", "PYSPARK_1_0"], var.format)
    error_message = "format must be SQL or PYSPARK_1_0."
  }
}

variable "sql_text" {
  description = "Inline SQL. Set this or pyspark, not both."
  type        = string
  default     = null
}

variable "pyspark" {
  description = <<-EOT
    PySpark artifacts staged in S3. The entry point is the script Clean Rooms
    runs; additional artifacts are extra modules or wheels it can import.
    role_arn must let Clean Rooms read those objects.
  EOT
  type = object({
    role_arn = string
    entry_point = object({
      bucket = string
      key    = string
    })
    additional_artifacts = optional(list(object({
      bucket = string
      key    = string
    })), [])
  })
  default = null
}

variable "parameters" {
  description = <<-EOT
    Template parameters, referenced as :name in the query body. Maximum 50.
    type is a SQL type such as VARCHAR, INTEGER, SMALLINT, DATE.
  EOT
  type = list(object({
    name          = string
    type          = string
    default_value = optional(string)
  }))
  default = []

  validation {
    condition     = length(var.parameters) <= 50
    error_message = "A template supports at most 50 parameters."
  }
}

variable "error_message_detail" {
  description = <<-EOT
    Verbosity of errors returned to the query runner. DETAILED aids PySpark
    debugging but can expose underlying data, so restrict it to non-production
    collaborations. Leave null for the service default.
  EOT
  type        = string
  default     = null
}

variable "synthetic_data" {
  description = <<-EOT
    Synthetic data generation parameters. epsilon is the privacy budget for
    generation and max_membership_inference_attack_score caps how well an
    attacker may infer membership in the source data.
  EOT
  type = object({
    epsilon                               = optional(number)
    max_membership_inference_attack_score = optional(number)
    column_mapping = optional(list(object({
      column_name         = string
      column_type         = string
      is_predictive_value = optional(bool)
    })), [])
  })
  default = null
}

variable "tags" {
  description = "Tags applied to the template."
  type        = map(string)
  default     = {}
}
