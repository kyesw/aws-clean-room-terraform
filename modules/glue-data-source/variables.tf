variable "name_prefix" {
  description = "Prefix for generated resource names."
  type        = string
}

variable "bucket_name" {
  description = "Explicit data bucket name. Defaults to <name_prefix>-data-<account id>."
  type        = string
  default     = null
}

variable "database_name" {
  description = "Glue Data Catalog database name."
  type        = string
}

variable "tables" {
  description = <<-EOT
    Glue tables to create in this database, keyed by table name.

    Each gets its own S3 prefix — defaulting to the table name — because Clean
    Rooms requires a table location to be a prefix, so two tables sharing one
    prefix would each read the other's files.
  EOT
  type = map(object({
    columns = list(object({
      name = string
      type = string
    }))

    data_format = optional(string, "csv")
    data_prefix = optional(string)

    partition_keys = optional(list(object({
      name = string
      type = string
    })), [])
  }))

  validation {
    condition = alltrue([
      for k, t in var.tables : contains(["csv", "csv_typed", "parquet"], t.data_format)
    ])
    error_message = "Each table's data_format must be csv, csv_typed or parquet."
  }
}

variable "create_kms_key" {
  description = "Create a customer managed KMS key for the data bucket."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "Existing KMS key for the data bucket. Requires create_kms_key = false."
  type        = string
  default     = null
}

variable "enable_lake_formation" {
  description = "Register the bucket with Lake Formation and grant table access to the listed principals."
  type        = bool
  default     = false
}

variable "lake_formation_principals" {
  description = <<-EOT
    Roles that receive Lake Formation SELECT/DESCRIBE on the table, as a map of
    label to role ARN.

    A map rather than a list because for_each keys must be known during plan,
    while the ARNs themselves usually come from a role created in the same run.
  EOT
  type        = map(string)
  default     = {}
}

variable "force_destroy" {
  description = <<-EOT
    Allow `terraform destroy` to delete the bucket along with every object and
    object version in it.

    The bucket is versioned, so without this a destroy fails with BucketNotEmpty
    as soon as any data has been uploaded. Appropriate for sample data; keep it
    false for anything you would miss.
  EOT
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
