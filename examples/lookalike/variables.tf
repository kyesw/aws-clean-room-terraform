variable "region" {
  description = "Region holding the Glue table and the model. Must match the collaboration's if the model will be associated to one."
  type        = string
  default     = "us-east-1"
}

variable "profile" {
  description = "AWS CLI profile for the account that owns the model and the training data."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names. Match the collaboration's to keep things recognisable."
  type        = string
  default     = "cr-split"
}

variable "training_dataset_name" {
  description = <<-EOT
    Name of the Clean Rooms ML training dataset. Defaults to
    <name_prefix>-training.

    Changing it after creation replaces the dataset, which orphans any audience
    model trained from it, so pick one and leave it.
  EOT
  type        = string
  default     = null
}

variable "training_dataset_description" {
  description = <<-EOT
    Description recorded on the training dataset.

    Create-only, like most of this resource: changing it forces REPLACEMENT, which
    orphans any audience model trained from the old dataset. Set it once. It is a
    separate variable rather than derived from name_prefix precisely so that
    renaming things elsewhere cannot quietly trigger a replacement here.
  EOT
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    ManagedBy = "terraform"
  }
}

# --- The population to train on -----------------------------------------------
#
# This account's own data, catalogued in Glue. Point these at the Glue database,
# table and bucket holding the training population; if they do not exist yet,
# modules/glue-data-source builds them — and note that an ML training table wants
# the csv_typed format, not csv, for the reason in doc/lookalike.md.
#
# There is deliberately no way to name another account's table. Clean Rooms ML
# resolves the training dataset inside the caller's account, so a lookalike model
# can only ever be trained on its owner's data.

variable "database_name" {
  description = "Glue database holding the training table."
  type        = string
}

variable "bucket" {
  description = "S3 bucket backing that table."
  type        = string
}

variable "kms_key_arns" {
  description = "KMS key protecting the data, as a single element list, or [] for SSE-S3."
  type        = list(string)
  default     = []
}

variable "table_name" {
  description = <<-EOT
    Glue table holding the user-item interactions to train on.

    Not your analytics table, in all likelihood. Lookalike training data must meet
    minimums that ordinary test tables miss by orders of magnitude:

      * at least 1,000,000 records
      * at least 100,000 unique user IDs, each with 2 or more interactions

    The table must also be readable with its DECLARED column types. A Glue table
    using OpenCSVSerde reports every column as a string no matter what the catalog
    says, and training then fails with "InvalidSchema: Invalid datatype for
    TIMESTAMP columns". modules/glue-data-source offers data_format = "csv_typed"
    for this, which uses LazySimpleSerDe instead.
  EOT
  type        = string
}

variable "schema" {
  description = <<-EOT
    Column roles. Exactly one column must be USER_ID; the others are ITEM_ID,
    TIMESTAMP, CATEGORICAL_FEATURE or NUMERICAL_FEATURE. A column may hold more
    than one role, hence a list per column.

    Required types, which the service enforces against the Glue catalog:

      USER_ID              string, int, bigint
      ITEM_ID              string, int, bigint
      TIMESTAMP            bigint, int, timestamp — Unix epoch SECONDS. A date
                           string such as "2026-05-10" is rejected.
      CATEGORICAL_FEATURE  string, int, float, bigint, double, boolean, array
      NUMERICAL_FEATURE    double, float, int, bigint
  EOT
  type = list(object({
    column_name  = string
    column_types = list(string)
  }))

  default = [
    { column_name = "user_id", column_types = ["USER_ID"] },
    { column_name = "item_id", column_types = ["ITEM_ID"] },
    { column_name = "event_ts", column_types = ["TIMESTAMP"] },
    { column_name = "category", column_types = ["CATEGORICAL_FEATURE"] },
    { column_name = "amount", column_types = ["NUMERICAL_FEATURE"] },
  ]

  validation {
    condition = length([
      for c in var.schema : c if contains(c.column_types, "USER_ID")
    ]) == 1
    error_message = "schema must mark exactly one column as USER_ID."
  }

  validation {
    condition = length([
      for c in var.schema : c if contains(c.column_types, "TIMESTAMP")
    ]) <= 1
    error_message = "schema may mark at most one column as TIMESTAMP."
  }
}

# --- The collaboration, for one command only ----------------------------------

variable "membership_id" {
  description = <<-EOT
    Membership to associate the configured model with, once you have one.

    Optional, and used by NO resource in this root — it only fills in the
    create-configured-audience-model-association command in the next_steps output.
    That is the point: this root is independent of any collaboration, and the only
    thing the collaboration contributes is the identifier for a CLI call you make
    later.

    From the collaboration root:
      cd ../collaboration/creator && terraform output -raw membership_id
  EOT
  type        = string
  default     = null
}

# --- Service role -------------------------------------------------------------

variable "create_role" {
  description = <<-EOT
    Create the role Clean Rooms ML assumes to read the training data.

    It must live in THIS account — Clean Rooms ML rejects a cross-account role
    with AccessDeniedException.
  EOT
  type        = bool
  default     = true
}

variable "role_arn" {
  description = "Existing role to use. Required when create_role is false."
  type        = string
  default     = null

  validation {
    condition     = var.create_role || var.role_arn != null
    error_message = "create_role = false requires role_arn."
  }
}

variable "propagation_seconds" {
  description = <<-EOT
    Wait after creating the role, before Clean Rooms ML is asked to assume it.

    CreateTrainingDataset validates the role immediately and IAM has not always
    propagated: without the wait the create fails and an identical re-apply
    seconds later succeeds.
  EOT
  type        = number
  default     = 30
}
