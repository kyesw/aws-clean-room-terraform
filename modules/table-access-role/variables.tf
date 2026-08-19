variable "name" {
  description = "Name of the IAM role."
  type        = string
}

variable "create_role" {
  description = <<-EOT
    Create the role. Set false and supply role_arn to use one your security team
    pre-created — it must already carry the trust and read permissions this module
    would otherwise write.
  EOT
  type        = bool
  default     = true
}

variable "role_arn" {
  description = "Existing role to use. Required when create_role is false."
  type        = string
  default     = null

  validation {
    condition     = var.role_arn == null || can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/", var.role_arn))
    error_message = "role_arn must be an IAM role ARN."
  }
}

variable "database_name" {
  description = "Glue database holding the tables to expose."
  type        = string
}

variable "table_names" {
  description = "Glue tables the role may read."
  type        = list(string)
}

variable "bucket_name" {
  description = "S3 bucket holding the table data."
  type        = string
}

variable "data_prefixes" {
  description = "Key prefixes within the bucket that the role may read."
  type        = list(string)
  default     = ["data"]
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

variable "allowed_membership_arns" {
  description = <<-EOT
    Membership ARNs allowed to cause this role to be assumed. Matched against
    aws:SourceArn.

    Include both:
      * the membership that owns the configured table association — Clean Rooms
        assumes the role when the association is created, to verify it can reach
        the table, and
      * the memberships that will run queries or jobs against the table.

    Omitting the owning membership makes association creation fail with
    "AccessDenied ... cannot assume role ... to access table(s)".
  EOT
  type        = list(string)
  default     = []
}

variable "allowed_membership_arn_patterns" {
  description = <<-EOT
    Membership ARN patterns allowed to cause this role to be assumed, matched
    against aws:SourceArn with ArnLike. Use this when you know the querying
    account but not its membership ID, e.g.
    ["arn:aws:cleanrooms:us-east-1:111122223333:membership/*"].

    Broader than allowed_membership_arns — prefer the exact ARN when you have it.
  EOT
  type        = list(string)
  default     = []
}

variable "query_runner_membership_ids" {
  description = <<-EOT
    Membership IDs of the members who can query. Matched against the
    sts:ExternalId that Clean Rooms supplies when assuming the role.
  EOT
  type        = list(string)
  default     = []
}

variable "enable_lake_formation" {
  description = "Grant lakeformation:GetDataAccess, required when the database is Lake Formation governed."
  type        = bool
  default     = false
}

variable "propagation_seconds" {
  description = <<-EOT
    How long to wait after creating the role before it is handed out.

    Clean Rooms validates the role when a configured table association is
    created, and fails with AccessDenied if IAM has not propagated yet. Only
    applies on the run that creates the role.
  EOT
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to the role."
  type        = map(string)
  default     = {}
}
