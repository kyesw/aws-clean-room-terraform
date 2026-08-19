variable "name" {
  description = "Base name for the ID namespace, its role and the association."
  type        = string
}

variable "description" {
  description = "Description applied to the namespace and the association."
  type        = string
  default     = null
}

variable "membership_id" {
  description = "Membership under which the namespace is associated to the collaboration."
  type        = string
}

variable "id_namespace_type" {
  description = <<-EOT
    SOURCE if this party supplies the IDs to be translated, TARGET if it supplies
    the IDs they map into. A collaboration needs one of each.
  EOT
  type        = string
  default     = "SOURCE"

  validation {
    condition     = contains(["SOURCE", "TARGET"], var.id_namespace_type)
    error_message = "id_namespace_type must be SOURCE or TARGET."
  }
}

# --- Underlying data --------------------------------------------------------

variable "database_name" {
  description = "Glue database holding the ID table."
  type        = string
}

variable "table_name" {
  description = "Glue table holding the IDs."
  type        = string
}

variable "bucket_name" {
  description = "S3 bucket backing the Glue table."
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

# --- Schema mapping ---------------------------------------------------------

variable "create_schema_mapping" {
  description = "Create an Entity Resolution schema mapping for the ID table."
  type        = bool
  default     = true
}

variable "schema_name" {
  description = <<-EOT
    Schema mapping name. Defaults to the module name with hyphens replaced by
    underscores. Required when create_schema_mapping is false.
  EOT
  type        = string
  default     = null
}

variable "mapped_input_fields" {
  description = <<-EOT
    Field mapping for the ID table. type is an Entity Resolution field type such
    as UNIQUE_ID, EMAIL_ADDRESS, PHONE_NUMBER, NAME, ADDRESS or PROVIDER_ID.
    Set hashed = true when the column already holds hashed values.
  EOT
  type = list(object({
    field_name = string
    type       = string
    group_name = optional(string)
    match_key  = optional(string)
    sub_type   = optional(string)
    hashed     = optional(bool)
  }))
  default = []

  validation {
    condition = length(var.mapped_input_fields) == 0 || (
      length([for f in var.mapped_input_fields : f if f.type == "UNIQUE_ID"]) == 1 &&
      length([for f in var.mapped_input_fields : f if f.match_key != null]) == 1
    )
    error_message = "mapped_input_fields needs exactly one UNIQUE_ID field and exactly one field with a match_key: a TARGET namespace's matching workflow is built from them."
  }
}

# --- ID namespace -----------------------------------------------------------

variable "create_id_namespace" {
  description = "Create the Entity Resolution ID namespace."
  type        = bool
  default     = true
}

variable "id_namespace_arn" {
  description = "Existing ID namespace ARN. Required when create_id_namespace is false."
  type        = string
  default     = null
}

variable "id_mapping_workflow_properties" {
  description = <<-EOT
    How IDs are matched. Use rule_based for first party rule matching, or
    provider for a third party identity provider from AWS Data Exchange.
  EOT
  type = object({
    id_mapping_type = optional(string, "RULE_BASED")

    rule_based = optional(object({
      # ONE_TO_ONE compares fields pairwise; MANY_TO_MANY compares across groups.
      attribute_matching_model = optional(string, "MANY_TO_MANY")
      record_matching_models   = optional(list(string))
      rule_definition_types    = optional(list(string))
      rules = list(object({
        rule_name     = string
        matching_keys = list(string)
      }))
    }))

    provider = optional(object({
      provider_service_arn   = string
      provider_configuration = optional(map(string))
    }))
  })
  default = null
}

variable "create_role" {
  description = "Create the Entity Resolution service role."
  type        = bool
  default     = true
}

variable "role_arn" {
  description = "Existing Entity Resolution role. Required when create_role is false."
  type        = string
  default     = null
}

# --- Association ------------------------------------------------------------

variable "manage_resource_policies" {
  description = <<-EOT
    Let Clean Rooms manage the resource policies on the ID namespace. Set false
    only if you manage them yourself via create_policy_statement.
  EOT
  type        = bool
  default     = true
}

variable "allow_use_as_dimension_column" {
  description = <<-EOT
    Allow the mapped ID column to be used as a dimension column in queries. This
    widens what collaborators can learn, so leave it off unless needed.
  EOT
  type        = bool
  default     = false
}

variable "create_policy_statement" {
  description = "Attach an explicit Entity Resolution resource policy statement."
  type        = bool
  default     = false
}

variable "policy_statement_actions" {
  description = "Actions granted by the explicit resource policy statement."
  type        = list(string)
  default     = ["entityresolution:CreateIdMappingWorkflow"]
}

variable "policy_statement_principals" {
  description = "Principals granted access by the explicit resource policy statement."
  type        = list(string)
  default     = []
}

variable "policy_statement_condition" {
  description = "Optional JSON encoded condition for the resource policy statement."
  type        = string
  default     = null
}

variable "matching_output_s3_path" {
  description = <<-EOT
    Where a TARGET namespace's matching workflow writes its resolved records.
    Defaults to s3://<bucket_name>/entityresolution-output/.

    Only used when id_namespace_type is TARGET.
  EOT
  type        = string
  default     = null
}

variable "match_purpose" {
  description = <<-EOT
    What the matching workflow's rules are for. IDENTIFIER_GENERATION when the
    output is a canonical ID, which is what ID mapping needs.
  EOT
  type        = string
  default     = "IDENTIFIER_GENERATION"
}

variable "schema_arn" {
  description = "Existing Entity Resolution schema mapping ARN. Required when create_schema_mapping is false and the namespace is TARGET."
  type        = string
  default     = null
}

variable "propagation_seconds" {
  description = <<-EOT
    Wait after creating the Entity Resolution service role, before Entity Resolution
    is asked to assume it.

    CreateMatchingWorkflow validates the role immediately and IAM is eventually
    consistent, so without this a first apply fails with a bare AccessDenied and an
    identical re-apply succeeds. Only costs anything on the run that creates the
    role. Raise it if you still see AccessDenied from Entity Resolution.
  EOT
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
