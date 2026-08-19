variable "collaboration_id" {
  description = "Identifier of the collaboration to join."
  type        = string
}

variable "name_prefix" {
  description = "Prefix used to name the results IAM role when this module creates it."
  type        = string
  default     = "clean-rooms"
}

variable "query_log_status" {
  description = "Whether this member's SQL query logs go to CloudWatch Logs."
  type        = string
  default     = "ENABLED"

  validation {
    condition     = contains(["ENABLED", "DISABLED"], var.query_log_status)
    error_message = "query_log_status must be ENABLED or DISABLED."
  }
}

variable "job_log_status" {
  description = <<-EOT
    Whether this member's PySpark job logs go to CloudWatch Logs. Can only be
    ENABLED if the collaboration itself has job logging enabled.
  EOT
  type        = string
  default     = null
}

variable "is_metrics_enabled" {
  description = "Opt this membership in to CloudWatch metrics. Requires the collaboration to allow it."
  type        = bool
  default     = null
}

variable "payment_configuration" {
  description = <<-EOT
    Confirms which compute costs this member accepts. Must match what the
    collaboration creator assigned to this member, otherwise membership
    creation fails.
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

# --- Result configuration ---------------------------------------------------

variable "results" {
  description = <<-EOT
    Default destination for query and job results, or null to configure none (in
    which case the query runner supplies a destination per query).

    Members who can only receive results must set this.

    This is a single nullable object rather than separate arguments on purpose:
    whether it is null has to be decidable during plan, because it gates whether
    the results IAM role gets created. Its *contents* may reference resources
    created in the same run — a bucket name that is not known until apply is
    fine. Set job_key_prefix to also configure a PySpark job destination.
  EOT
  type = object({
    bucket             = string
    key_prefix         = optional(string, "query-results")
    format             = optional(string, "PARQUET")
    single_file_output = optional(bool)

    # A list so its length is known during plan even when the ARN is not.
    kms_key_arns = optional(list(string), [])

    # Null means "do not configure a job result destination".
    job_key_prefix = optional(string)
  })
  default = null

  validation {
    condition     = var.results == null || contains(["CSV", "PARQUET"], try(var.results.format, "PARQUET"))
    error_message = "results.format must be CSV or PARQUET."
  }
}

# --- Results service role ---------------------------------------------------

variable "create_results_role" {
  description = <<-EOT
    Create the IAM role Clean Rooms assumes to write results. Ignored when
    results is null, or when results_role_arn is supplied.
  EOT
  type        = bool
  default     = true
}

variable "results_role_name" {
  description = "Explicit name for the created results role. Defaults to <name_prefix>-cleanrooms-results."
  type        = string
  default     = null
}

variable "results_role_arn" {
  description = <<-EOT
    Use an existing results role instead of creating one. Must be statically
    known or null, since it decides whether a role is created.
  EOT
  type        = string
  default     = null
}

variable "create_service_linked_role" {
  description = <<-EOT
    Create AWSServiceRoleForAWSCleanRooms. Clean Rooms will not create a
    membership until this role exists in the account, failing with a bare
    "Service Linked Role does not exist", so it defaults to true.

    The role is account-global. Set false when it already exists — an earlier
    apply, another stack, or simply having opened the Clean Rooms console — or
    the apply fails with EntityAlreadyExists.

    Note that destroying this deletes the account's Clean Rooms service-linked
    role. If other Clean Rooms workloads share the account, set this false and
    manage the role separately.
  EOT
  type        = bool
  default     = true
}

variable "service_linked_role_propagation_seconds" {
  description = <<-EOT
    How long to wait after creating the service-linked role before creating the
    membership.

    Clean Rooms fails with "Service Linked Role does not exist" for a while after
    IAM reports the role created, so a plain depends_on is not sufficient. Only
    applies on the run that creates the role.
  EOT
  type        = number
  default     = 60
}

variable "tags" {
  description = "Tags applied to the membership and the results role."
  type        = map(string)
  default     = {}
}
