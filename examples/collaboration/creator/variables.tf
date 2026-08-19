variable "region" {
  description = "Region for the collaboration. The member must use the same Region."
  type        = string
  default     = "us-east-1"
}

variable "profile" {
  description = "AWS CLI profile for the creator account."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for all resource names."
  type        = string
  default     = "cr-split"
}

variable "creator_display_name" {
  description = "Display name shown for the creator in the collaboration."
  type        = string
  default     = "CreatorCo"
}

variable "member_account_id" {
  description = <<-EOT
    Account ID to invite. Must be set before the member can join — the members
    list *is* the invitation, and changing it later replaces the collaboration.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.member_account_id))
    error_message = "member_account_id must be a 12 digit AWS account ID."
  }
}

variable "member_display_name" {
  description = "Display name shown for the invited member."
  type        = string
  default     = "MemberCo"
}

variable "contribute_data" {
  description = <<-EOT
    Expose this account's tables: the table access role, the configured tables and
    their associations. Your S3 data and Glue catalog are prerequisites, not
    something this creates.

    Set false to test only the collaboration and membership mechanics — a
    collaboration with no configured tables is valid, and the member still goes
    from Invited to Active. Nothing will be queryable until it is true.
  EOT
  type        = bool
  default     = true

  # Without this the failure is a MalformedPolicyDocument from inside
  # modules/table-access-role, or a Glue ARN interpolated with a null database
  # name — neither of which names the variable actually missing. This is the
  # single most likely first-apply mistake: contribute_data defaults to true and
  # configured_tables ships with a default entry, so a tfvars that sets only
  # profile and member_account_id reaches here with no data plane wiring at all.
  validation {
    condition = !(var.contribute_data && length(var.configured_tables) > 0) || alltrue([
      var.database_name != null,
      var.bucket != null,
      length(var.data_prefixes) > 0,
    ])
    error_message = "contribute_data = true requires database_name, bucket and data_prefixes in terraform.tfvars — the Glue database, the S3 bucket behind it, and one S3 prefix per table. Set contribute_data = false to join without exposing any table."
  }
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
    customers = {
      table_name      = "customers"
      allowed_columns = ["user_id", "segment", "country", "signup_date", "loyalty_tier"]
      description     = "Creator customer segments"

      aggregation_rule = {
        aggregate_columns = [
          { column_names = ["user_id"], function = "COUNT_DISTINCT" },
        ]

        join_columns = ["user_id"]

        # Deliberately no join_required. QUERY_RUNNER means "must be joined
        # against a table the query runner owns" — and the creator IS the query
        # runner, so imposing it on the creator's own table is unsatisfiable.
        # The member's table does set it, which is where it belongs.

        dimension_columns = ["segment", "country", "loyalty_tier"]
        scalar_functions  = ["LOWER", "UPPER", "TRIM", "SUBSTRING"]

        # Suppress output rows covering fewer than 2 distinct users. Raise this
        # for real data; 2 only exists so the sample set returns something.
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

# --- Analysis templates ------------------------------------------------------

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

variable "force_destroy_artifacts" {
  description = "Let destroy delete the versioned artifact bucket and its contents."
  type        = bool
  default     = true
}

# --- Who pays for what -------------------------------------------------------

variable "payment" {
  description = <<-EOT
    Which parties are ELIGIBLE to pay each compute cost centre.

    This is an allowlist of payer candidates, not an allocation. Setting a centre
    true on BOTH sides is legal and means either may be billed — the API says "one
    or more members can be configured as payer candidates". Leaving it false on
    both falls back to the service default, which bills the member who can query.

    Nothing here splits a cost. Each query is billed WHOLLY to one account. The
    default is whoever RUNS the query, and a submitter may instead name any other
    candidate:

      aws cleanrooms start-protected-query ... \
        --query-compute-payer-account-id <account>

    and --job-compute-payer-account-id for PySpark. Naming a non-candidate is
    rejected before anything runs ("not configured as a payer candidate"). The
    choice is recorded on the query as queryComputePayerAccountId.

    So with both sides listed, each funds its own analyses by default, which is
    usually what you want. With only ONE side listed, that side pays for every
    query regardless of who ran it — making the member the sole candidate bills it
    for queries the creator runs, even though the member cannot query or see
    results.

    This drives three things at once — the creator's share, the member's assigned
    share, and the creator's own confirmation — so they cannot drift.

    Changing it after the first apply replaces the collaboration and every
    membership under it, because members is replacement-only in the resource. The
    SERVICE is less strict: CreateCollaborationChangeRequest can reassign payers on
    a live collaboration, out of band from Terraform. See doc/gotchas.md.
  EOT
  type = object({
    creator = optional(object({
      query_compute             = optional(bool, false)
      job_compute               = optional(bool, false)
      model_training            = optional(bool, false)
      model_inference           = optional(bool, false)
      synthetic_data_generation = optional(bool, false)
    }), {})

    member = optional(object({
      query_compute             = optional(bool, false)
      job_compute               = optional(bool, false)
      model_training            = optional(bool, false)
      model_inference           = optional(bool, false)
      synthetic_data_generation = optional(bool, false)
    }), {})
  })

  default = {
    creator = {
      query_compute = true
    }
  }

  # There is deliberately NO validation forbidding the same centre on both sides.
  # An earlier version rejected it as "only one party may be responsible", which was
  # wrong: the API documents that "one or more members can be configured as payer
  # candidates", and the console offers the payer list as a multi-select. Blocking it
  # made a legitimate arrangement — either side may fund a query, chosen per
  # submission — impossible to express.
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
    enabled = optional(bool, true)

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

# --- Collaboration shape -----------------------------------------------------

variable "collaboration" {
  description = <<-EOT
    Collaboration level settings.

    name and description default to values derived from name_prefix and
    creator_display_name.

    analytics_engine: CLEAN_ROOMS_SQL was withdrawn on 2025-07-16, so SPARK is
    the only forward looking choice.

    allowed_result_regions restricts where results may be written. null means no
    restriction.

    data_encryption_metadata turns on Cryptographic Computing (C3R), where
    members encrypt data client side before it reaches Clean Rooms. It cannot be
    added to an existing collaboration.
  EOT
  type = object({
    name        = optional(string)
    description = optional(string)

    analytics_engine           = optional(string, "SPARK")
    allowed_result_regions     = optional(set(string))
    auto_approved_change_types = optional(set(string))

    data_encryption_metadata = optional(object({
      allow_cleartext                             = bool
      allow_duplicates                            = bool
      allow_joins_on_columns_with_different_names = bool
      preserve_nulls                              = bool
    }))
  })
  default = {}

  validation {
    condition     = contains(["SPARK", "CLEAN_ROOMS_SQL"], var.collaboration.analytics_engine)
    error_message = "collaboration.analytics_engine must be SPARK or CLEAN_ROOMS_SQL."
  }
}

# --- Who can do what ---------------------------------------------------------

variable "abilities" {
  description = <<-EOT
    What each party may do. Separate from payment: the payer need not be the
    query runner.

      CAN_QUERY            run SQL protected queries
      CAN_RUN_JOB          run PySpark protected jobs
      CAN_RECEIVE_RESULTS  receive query or job output

    An empty list is meaningful — it makes that account a data contributor only,
    able to register tables but never to query or see results.

    ML abilities are a separate axis: CAN_RECEIVE_MODEL_OUTPUT and
    CAN_RECEIVE_INFERENCE_OUTPUT. Leave null when not using Clean Rooms ML.

    All of these are replacement-only in the API: changing them recreates the
    collaboration and every membership under it. A first-apply decision.
  EOT
  type = object({
    creator    = optional(list(string), ["CAN_QUERY", "CAN_RECEIVE_RESULTS"])
    creator_ml = optional(list(string))
    member     = optional(list(string), [])
    member_ml  = optional(list(string))
  })
  default = {}

  validation {
    condition = alltrue([
      for a in concat(var.abilities.creator, var.abilities.member) :
      contains(["CAN_QUERY", "CAN_RUN_JOB", "CAN_RECEIVE_RESULTS"], a)
    ])
    error_message = "Abilities must be CAN_QUERY, CAN_RUN_JOB or CAN_RECEIVE_RESULTS."
  }

  validation {
    condition = alltrue([
      for a in concat(coalesce(var.abilities.creator_ml, []), coalesce(var.abilities.member_ml, [])) :
      contains(["CAN_RECEIVE_MODEL_OUTPUT", "CAN_RECEIVE_INFERENCE_OUTPUT"], a)
    ])
    error_message = "ML abilities must be CAN_RECEIVE_MODEL_OUTPUT or CAN_RECEIVE_INFERENCE_OUTPUT."
  }
}

# --- Logging and metrics -----------------------------------------------------

variable "logging" {
  description = <<-EOT
    CloudWatch logging and metrics.

    The collaboration setting is permission; the membership setting is the opt in.
    A membership cannot enable job logging unless the collaboration allows it.

    Job log status is null by default because PySpark is off unless CAN_RUN_JOB
    is granted. Collaboration job_log_status is replacement-only.
  EOT
  type = object({
    collaboration_query_log_status = optional(string, "ENABLED")
    collaboration_job_log_status   = optional(string)
    membership_query_log_status    = optional(string, "ENABLED")
    membership_job_log_status      = optional(string)
    metrics_enabled                = optional(bool, true)
  })
  default = {}

  validation {
    condition = alltrue([
      for v in [
        var.logging.collaboration_query_log_status,
        var.logging.collaboration_job_log_status,
        var.logging.membership_query_log_status,
        var.logging.membership_job_log_status,
      ] : v == null || contains(["ENABLED", "DISABLED"], coalesce(v, "ENABLED"))
    ])
    error_message = "Log statuses must be ENABLED or DISABLED."
  }
}

# --- Bootstrap timing --------------------------------------------------------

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

variable "analysis_artifact_prefix" {
  description = "Key prefix under which PySpark sources are uploaded in the artifact bucket."
  type        = string
  default     = "jobs"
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

    No ML role here. Clean Rooms ML lookalike modelling has its own root,
    examples/lookalike, because it does not share this collaboration's lifecycle.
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
