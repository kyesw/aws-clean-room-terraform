variable "region" {
  description = "Must match the Region the collaboration was created in."
  type        = string
  default     = "us-east-1"
}

variable "profile" {
  description = "AWS CLI profile for the member account."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for all resource names."
  type        = string
  default     = "cr-split"
}

variable "collaboration_id" {
  description = <<-EOT
    Identifier of the existing collaboration to join, from the creator's
    `collaboration_id` output.

    If you were invited out of band, find it with:
      aws cleanrooms list-collaborations --member-status INVITED
  EOT
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.collaboration_id))
    error_message = "collaboration_id must be a UUID."
  }
}

variable "query_runner_account_id" {
  description = <<-EOT
    Account ID of the member who runs queries — normally the creator. Only needed
    when contribute_data is true, to scope the table access role's trust policy.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.query_runner_account_id == null || can(regex("^[0-9]{12}$", coalesce(var.query_runner_account_id, "000000000000")))
    error_message = "query_runner_account_id must be a 12 digit AWS account ID."
  }
}

variable "query_runner_membership_arn" {
  description = <<-EOT
    Query runner's membership ARN, if they shared it. Produces the tightest
    trust policy on the table access role. Leave null to fall back to a pattern
    over query_runner_account_id.
  EOT
  type        = string
  default     = null
}

variable "query_runner_membership_id" {
  description = <<-EOT
    Query runner's membership ID, if they shared it. Used to match the
    sts:ExternalId that Clean Rooms presents when assuming the table access role.
  EOT
  type        = string
  default     = null
}

variable "result_receiver_account_ids" {
  description = <<-EOT
    Accounts permitted to receive results derived from this member's table. An
    empty list means any member with CAN_RECEIVE_RESULTS.
  EOT
  type        = list(string)
  default     = []
}

variable "contribute_data" {
  description = <<-EOT
    Expose this account's tables: the table access role, the configured tables and
    their associations. Your S3 data and Glue catalog are prerequisites, not
    something this creates.

    Set false to test only joining the collaboration. In that mode
    collaboration_id is the single value you need from the creator.
  EOT
  type        = bool
  default     = true

  # Without this the failure is a MalformedPolicyDocument from inside
  # modules/table-access-role, or a Glue ARN interpolated with a null database
  # name — neither of which names the variable actually missing. This is the
  # single most likely first-apply mistake: contribute_data defaults to true and
  # configured_tables ships with a default entry, so a tfvars that sets only
  # profile and collaboration_id reaches here with no data plane wiring at all.
  validation {
    condition = !(var.contribute_data && length(var.configured_tables) > 0) || alltrue([
      var.database_name != null,
      var.bucket != null,
      length(var.data_prefixes) > 0,
    ])
    error_message = "contribute_data = true requires database_name, bucket and data_prefixes in terraform.tfvars — the Glue database, the S3 bucket behind it, and one S3 prefix per table. Set contribute_data = false to join without exposing any table."
  }
}

variable "verify_collaboration" {
  description = <<-EOT
    Read the collaboration through Cloud Control before joining, to confirm the
    member list. May be denied for a collaboration this account did not create,
    hence off by default.
  EOT
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    ManagedBy = "terraform"
  }
}

# --- The Glue table to expose ------------------------------------------------
#
# These describe data this account already owns: an S3 bucket, the Glue database
# and tables catalogued over it, and the KMS key protecting it. Clean Rooms never
# creates or moves your data; it reads it in place through the table access role.
#
# If the Glue catalog entries do not exist yet, modules/glue-data-source builds a
# bucket, database and tables in the shape Clean Rooms expects — one S3 prefix per
# table, because a Clean Rooms table location must be a prefix.
#
# Only needed when contribute_data is true.

variable "database_name" {
  description = "Glue database holding the table to expose."
  type        = string
  default     = null
}

variable "bucket" {
  description = "S3 bucket backing the Glue table."
  type        = string
  default     = null
}

variable "data_prefixes" {
  description = <<-EOT
    Every S3 prefix the tables read, one per table. The table access role is
    granted s3:GetObject on each. One prefix per table, not one shared prefix:
    a Clean Rooms table location is a prefix rather than an object.

    Required whenever contribute_data is true. Left empty, the role would carry
    no s3:GetObject grant at all, so modules/table-access-role refuses to build
    it — better a plan-time error than a role that applies cleanly and then
    fails every query with AccessDenied.
  EOT
  type        = list(string)
  default     = []
}

variable "kms_key_arns" {
  description = "KMS key protecting the data, as a single element list, or [] for SSE-S3."
  type        = list(string)
  default     = []
}

variable "configured_tables" {
  description = <<-EOT
    Tables to expose to the collaboration, keyed by the name query authors
    reference in SQL.

    Each entry names its own underlying Glue table. Several entries may name the
    same one — a configured table carries exactly one analysis rule, so that is how
    one dataset is exposed under more than one rule.

    Set exactly one of aggregation_rule, list_rule or custom_rule per entry.
  EOT
  type = map(object({
    # The underlying Glue table. Required and explicit: several entries may name
    # the same Glue table, which is how one dataset is exposed under more than one
    # analysis rule.
    table_name      = string
    allowed_columns = list(string)
    description     = optional(string)

    analysis_method           = optional(string, "DIRECT_QUERY")
    selected_analysis_methods = optional(list(string))

    aggregation_rule = optional(object({
      aggregate_columns = list(object({
        column_names = list(string)
        function     = string
      }))
      join_columns           = list(string)
      join_required          = optional(string)
      allowed_join_operators = optional(list(string))
      dimension_columns      = optional(list(string), [])
      scalar_functions       = optional(list(string), [])
      output_constraints = list(object({
        column_name = string
        minimum     = number
        type        = optional(string, "COUNT_DISTINCT")
      }))
      additional_analyses = optional(string)
    }))

    list_rule = optional(object({
      join_columns           = list(string)
      list_columns           = optional(list(string), [])
      allowed_join_operators = optional(list(string))
      additional_analyses    = optional(string)
    }))

    custom_rule = optional(object({
      allowed_analyses             = list(string)
      allowed_analysis_providers   = optional(list(string))
      disallowed_output_columns    = optional(list(string))
      additional_analyses          = optional(string)
      differential_privacy_columns = optional(list(string), [])
    }))

    # Association level controls. null on result receivers falls back to the
    # root's default for this side.
    allowed_result_receivers    = optional(list(string))
    allowed_additional_analyses = optional(list(string))
  }))

  default = {
    transactions = {
      table_name      = "transactions"
      allowed_columns = ["user_id", "order_id", "order_date", "amount", "category"]
      description     = "Member transactions, aggregate results only"

      aggregation_rule = {
        aggregate_columns = [
          { column_names = ["user_id"], function = "COUNT_DISTINCT" },
          { column_names = ["amount"], function = "SUM" },
          { column_names = ["amount"], function = "AVG" },
        ]

        join_columns = ["user_id"]

        # The data provider's guardrail: analysable only alongside the query
        # runner's own users, never swept on its own.
        join_required = "QUERY_RUNNER"

        dimension_columns = ["order_date", "category"]
        scalar_functions  = ["LOWER", "UPPER", "TRIM", "SUBSTRING"]

        output_constraints = [
          { column_name = "user_id", minimum = 2 },
        ]
      }
    }
  }

  validation {
    condition = alltrue([
      for k, t in var.configured_tables :
      1 == length([for r in [t.aggregation_rule, t.list_rule, t.custom_rule] : r if r != null])
    ])
    error_message = "Each configured_tables entry must set exactly one of aggregation_rule, list_rule or custom_rule."
  }
}

# --- Who pays for what -------------------------------------------------------

variable "payment" {
  description = <<-EOT
    Cost centres this account accepts eligibility for. Must mirror exactly what
    the creator assigned to it in the creator root's var.payment.member.

    The API rejects a mismatch in both directions: claiming a cost you were not
    assigned, and declining one you were. All false is correct when the creator
    kept everything.

    Accepting a centre makes this account a payer *candidate*. What that costs
    depends on whether the other side is a candidate too:

      * both sides candidates — each pays for the queries it runs, by default
      * this account the ONLY candidate — it pays for every query in the
        collaboration, including ones the other party runs and receives results for

    Either way a submitter may name any candidate explicitly with
    --query-compute-payer-account-id, so the service does not police the split.
    Agree it with the other party.
  EOT
  type = object({
    query_compute             = optional(bool, false)
    job_compute               = optional(bool, false)
    model_training            = optional(bool, false)
    model_inference           = optional(bool, false)
    synthetic_data_generation = optional(bool, false)
  })

  default = {}
}

# --- Where results go --------------------------------------------------------

variable "results" {
  description = <<-EOT
    Default destination for query and job results.

    enabled = false switches the default result configuration off entirely; the
    query runner then supplies a destination per query. A member who can *only*
    receive results must have it enabled.

    create_bucket = true builds the bucket here, named from name_prefix unless
    bucket is given. Set create_bucket = false and bucket = "..." to point at one
    you already own.

    job_key_prefix = null means no PySpark job destination is configured. The job
    variant deliberately has no format or single_file_output — the job itself
    decides its output layout.

    Setting this when the account lacks CAN_RECEIVE_RESULTS is rejected.
  EOT
  type = object({
    enabled = optional(bool, false)

    create_bucket = optional(bool, true)
    bucket        = optional(string)
    force_destroy = optional(bool, true)

    # A list so its length is known during plan. [] means SSE-S3.
    kms_key_arns = optional(list(string), [])

    key_prefix         = optional(string, "query-results")
    format             = optional(string, "PARQUET")
    single_file_output = optional(bool)

    job_key_prefix = optional(string)
  })
  default = {}

  validation {
    condition     = contains(["CSV", "PARQUET"], var.results.format)
    error_message = "results.format must be CSV or PARQUET."
  }

  validation {
    condition     = !var.results.enabled || var.results.create_bucket || var.results.bucket != null
    error_message = "With create_bucket = false you must supply results.bucket."
  }

  validation {
    condition     = length(var.results.kms_key_arns) <= 1
    error_message = "At most one KMS key can protect the results bucket."
  }
}

# --- Logging and metrics -----------------------------------------------------

variable "logging" {
  description = <<-EOT
    This membership's CloudWatch logging and metrics opt-in.

    Only the membership half applies here — the collaboration half belongs to the
    creator. Job logging cannot be enabled unless the collaboration allows it.

    metrics_enabled is null by default, leaving it to the service, which is what
    this membership was created with.
  EOT
  type = object({
    query_log_status = optional(string, "ENABLED")
    job_log_status   = optional(string)
    metrics_enabled  = optional(bool)
  })
  default = {}

  validation {
    condition = alltrue([
      for v in [var.logging.query_log_status, var.logging.job_log_status] :
      v == null || contains(["ENABLED", "DISABLED"], coalesce(v, "ENABLED"))
    ])
    error_message = "Log statuses must be ENABLED or DISABLED."
  }
}

variable "bootstrap" {
  description = <<-EOT
    Account level prerequisites and the IAM propagation waits around them.

    Clean Rooms refuses to create a membership until AWSServiceRoleForAWSCleanRooms
    exists, and then refuses again for a while after IAM reports it created — so
    both a create flag and a wait are needed. Set create_service_linked_role false
    when the role already exists, or the apply fails with EntityAlreadyExists.

    Raise the wait values if you see "Service Linked Role does not exist" or
    "AccessDenied ... cannot assume role ... to access table(s)".
  EOT
  type = object({
    create_service_linked_role              = optional(bool, true)
    service_linked_role_propagation_seconds = optional(number, 60)
    table_access_role_propagation_seconds   = optional(number, 30)
  })
  default = {}
}

variable "analysis_templates" {
  description = <<-EOT
    Reusable analyses authored by this membership, keyed by template name.
    Letters, digits, underscores and spaces only — the API rejects hyphens.

    format is SQL or PYSPARK_1_0, and the two can coexist in one map.

      SQL          set sql_text. Parameters are referenced as :name.
      PYSPARK_1_0  set pyspark_entry_point to a filename from
                   var.analysis_artifacts. The artifact bucket, upload and IAM
                   role are created automatically when any entry uses this
                   format.

    Template names can be used directly in a configured table's
    custom_rule.allowed_analyses — the root swaps in the ARN.
  EOT
  type = map(object({
    format      = optional(string, "SQL")
    description = optional(string)

    # SQL only.
    sql_text = optional(string)

    # PYSPARK_1_0 only. Filenames relative to var.analysis_artifacts.
    pyspark_entry_point          = optional(string)
    pyspark_additional_artifacts = optional(list(string), [])

    # type is a SQL type such as VARCHAR, INTEGER, DATE.
    parameters = optional(list(object({
      name          = string
      type          = string
      default_value = optional(string)
    })), [])

    # DETAILED aids PySpark debugging but can echo underlying data.
    error_message_detail = optional(string)
  }))
  default = {}

  validation {
    condition = alltrue([
      for k, t in var.analysis_templates : contains(["SQL", "PYSPARK_1_0"], t.format)
    ])
    error_message = "analysis_templates format must be SQL or PYSPARK_1_0."
  }

  validation {
    condition = alltrue([
      for k, t in var.analysis_templates :
      t.format != "SQL" || t.sql_text != null
    ])
    error_message = "A SQL analysis template must set sql_text."
  }

  validation {
    condition = alltrue([
      for k, t in var.analysis_templates :
      t.format != "PYSPARK_1_0" || t.pyspark_entry_point != null
    ])
    error_message = "A PYSPARK_1_0 analysis template must set pyspark_entry_point."
  }

  validation {
    condition = alltrue([
      for k, t in var.analysis_templates : can(regex("^[a-zA-Z0-9_][a-zA-Z0-9_ ]*$", k))
    ])
    error_message = "Template names may contain only letters, digits, underscores and spaces."
  }
}

variable "analysis_artifacts" {
  description = <<-EOT
    PySpark sources to upload, as a map of filename to local path. Uploaded under
    the jobs/ prefix of the artifact bucket. Only used when a template has
    format = PYSPARK_1_0.
  EOT
  type        = map(string)
  default     = {}
}

variable "analysis_artifact_prefix" {
  description = "Key prefix under which PySpark sources are uploaded in the artifact bucket."
  type        = string
  default     = "jobs"
}

variable "force_destroy_artifacts" {
  description = "Let destroy delete the versioned artifact bucket and its contents."
  type        = bool
  default     = true
}

# --- Differential privacy budget ---------------------------------------------

variable "privacy_budget" {
  description = <<-EOT
    Differential privacy policy for this member's DP protected tables.

    Required as soon as any configured_tables entry sets
    custom_rule.differential_privacy_columns — without it the table exists but
    cannot be queried.

    epsilon is the total budget for the refresh period, 1-20: lower is more
    private and permits fewer queries. users_noise_per_query, 10-100, trades
    accuracy for budget: higher values spend less per query.

    auto_refresh = CALENDAR_MONTH grants a fresh budget monthly, which suits
    continuously arriving data. Use NONE for a fixed cohort, otherwise repeated
    queries across refreshes accumulate information about the same individuals.
  EOT
  type = object({
    enabled             = optional(bool, false)
    privacy_budget_type = optional(string, "DIFFERENTIAL_PRIVACY")
    auto_refresh        = optional(string, "NONE")

    epsilon               = optional(number, 10)
    users_noise_per_query = optional(number, 30)
  })
  default = {}

  validation {
    condition     = contains(["DIFFERENTIAL_PRIVACY", "ACCESS_BUDGET"], var.privacy_budget.privacy_budget_type)
    error_message = "privacy_budget.privacy_budget_type must be DIFFERENTIAL_PRIVACY or ACCESS_BUDGET."
  }

  validation {
    condition     = contains(["CALENDAR_MONTH", "NONE"], var.privacy_budget.auto_refresh)
    error_message = "privacy_budget.auto_refresh must be CALENDAR_MONTH or NONE."
  }

  validation {
    condition     = var.privacy_budget.epsilon >= 1 && var.privacy_budget.epsilon <= 20
    error_message = "privacy_budget.epsilon must be between 1 and 20."
  }

  validation {
    condition     = var.privacy_budget.users_noise_per_query >= 10 && var.privacy_budget.users_noise_per_query <= 100
    error_message = "privacy_budget.users_noise_per_query must be between 10 and 100."
  }
}


# --- Service roles -----------------------------------------------------------

variable "service_roles" {
  description = <<-EOT
    The IAM roles Clean Rooms assumes on your behalf. All are created for you by
    default; set the matching *_create to false and supply an ARN to use roles a
    security team pre-created.

    A supplied role must already carry the right trust policy and permissions —
    this module will not modify it, and Clean Rooms validates it when a
    configured table association is created, so a wrong one fails there.

      results       writes query and job results to S3
      table_access  reads the Glue table, its S3 data and KMS key

    No ML role here. The lookalike model is owned by whoever registers the training
    data, which in this example is the creator. This side supplies only a seed list
    of user IDs, passed per audience generation job rather than registered as
    infrastructure.
  EOT
  type = object({
    results_create = optional(bool, true)
    results_name   = optional(string)
    results_arn    = optional(string)

    table_access_create = optional(bool, true)
    table_access_name   = optional(string)
    table_access_arn    = optional(string)

  })
  default = {}

  validation {
    condition     = var.service_roles.results_create || var.service_roles.results_arn != null
    error_message = "results_create = false requires service_roles.results_arn."
  }

  validation {
    condition     = var.service_roles.table_access_create || var.service_roles.table_access_arn != null
    error_message = "table_access_create = false requires service_roles.table_access_arn."
  }
}
