variable "name" {
  description = "Name of the training dataset and base name of its service role."
  type        = string
}

variable "description" {
  description = "Description of the training dataset."
  type        = string
  default     = null
}

variable "database_name" {
  description = "Glue database containing the training tables."
  type        = string
}

variable "bucket_name" {
  description = "S3 bucket backing the training tables."
  type        = string
}

variable "kms_key_arns" {
  description = <<-EOT
    KMS keys protecting the data, or [] for none.

    A list rather than a nullable string so its length is known during plan: the
    key is often created in the same run, making its ARN unknown, and a count or
    for_each cannot depend on an unknown value.
  EOT
  type        = list(string)
  default     = []
}

variable "datasets" {
  description = <<-EOT
    Training inputs. type is INTERACTIONS today. Each schema entry maps a column
    to its role: USER_ID, ITEM_ID, TIMESTAMP, CATEGORICAL_FEATURE or
    NUMERICAL_FEATURE. column_types is a list because a column can serve more
    than one role.
  EOT
  type = list(object({
    type       = optional(string, "INTERACTIONS")
    table_name = string
    catalog_id = optional(string)
    schema = list(object({
      column_name  = string
      column_types = list(string)
    }))
  }))

  validation {
    condition     = length(var.datasets) >= 1
    error_message = "At least one dataset is required."
  }
}

variable "create_role" {
  description = "Create the Clean Rooms ML service role for reading training data."
  type        = bool
  default     = true
}

variable "role_arn" {
  description = <<-EOT
    Existing role for Clean Rooms ML to read the training data. Required when
    create_role is false. Must live in this account — cross-account roles are
    rejected with AccessDeniedException.
  EOT
  type        = string
  default     = null
}

variable "propagation_seconds" {
  description = <<-EOT
    Wait after creating the service role, before Clean Rooms ML is asked to assume
    it.

    CreateTrainingDataset validates the role immediately, and IAM has not always
    propagated by then: the create fails, and an identical re-apply seconds later
    succeeds. Only applies on the run that creates the role.
  EOT
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
