variable "region" {
  description = "Must match the collaboration's Region and the identity graph's."
  type        = string
  default     = "us-east-1"
}

variable "profile" {
  description = "AWS CLI profile for THIS account. No second provider — nothing here is cross-account."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names. Match the collaboration's."
  type        = string
  default     = "cr-split"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    ManagedBy = "terraform"
  }
}

# --- From the collaboration ----------------------------------------------------

variable "membership_id" {
  description = <<-EOT
    This account's membership in the collaboration. The ID namespace association
    hangs off it, which is the one part of this root that is collaboration-scoped.

      cd ../../collaboration/creator && terraform output -raw membership_id

    Everything else here is account-level and outlives the collaboration — which is
    why this is a separate root.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.membership_id))
    error_message = "membership_id must be a UUID."
  }
}

# --- The namespace -------------------------------------------------------------

variable "namespace_type" {
  description = <<-EOT
    SOURCE contributes the IDs to be translated; TARGET the IDs they become. A
    collaboration needs exactly one of each, so the two sides must not both use the
    same value.

    The two are NOT symmetric in cost. A TARGET additionally builds a canonicalising
    Entity Resolution matching workflow, which must be run before mapping works.
    A SOURCE points straight at its Glue table.
  EOT
  type        = string
  default     = "SOURCE"

  validation {
    condition     = contains(["SOURCE", "TARGET"], var.namespace_type)
    error_message = "namespace_type must be SOURCE or TARGET."
  }
}

variable "namespace_name" {
  description = "Namespace name. Defaults to <name_prefix>-creator-ids."
  type        = string
  default     = null
}

variable "namespace_description" {
  description = "Free text recorded on the namespace."
  type        = string
  default     = "Internal IDs keyed by a shared hashed attribute"
}

variable "rule_definition_types" {
  description = <<-EOT
    Which rule sets this namespace offers. BOTH sides must declare the same set:
    ../mapping picks one, and a namespace that does not offer it fails to populate
    with "Invalid ruleDefinitionType <x> in IdMapping RuleBasedConfig".

    Declaring both is why the default is ["SOURCE", "TARGET"] regardless of this
    namespace's own type.
  EOT
  type        = list(string)
  default     = ["SOURCE", "TARGET"]
}

variable "allow_use_as_dimension_column" {
  description = <<-EOT
    Let collaborators GROUP BY the mapped ID.

    Widens what they can learn — leave off unless an analysis genuinely needs it.
  EOT
  type        = bool
  default     = false
}

# --- The identity graph --------------------------------------------------------
#
# One row per person: this party's internal ID, plus an attribute both parties
# share. Usually a separate Glue database from the analytics tables so the
# identifiers are never queryable as ordinary columns.
#
#   Point these at the Glue database, table and bucket holding it. If they do not
#   exist yet, modules/glue-data-source builds them in the shape Clean Rooms wants.

variable "identity_database_name" {
  description = "Glue database holding the identity graph."
  type        = string
}

variable "identity_table_name" {
  description = "Glue table holding the identity graph."
  type        = string
  default     = "identity_graph"
}

variable "identity_bucket" {
  description = "S3 bucket backing that table."
  type        = string
}

variable "identity_kms_key_arns" {
  description = "KMS key protecting it, as a single element list, or [] for SSE-S3."
  type        = list(string)
  default     = []
}

# --- Which columns mean what ---------------------------------------------------

variable "unique_id_column" {
  description = "Column identifying a record — this party's own internal ID."
  type        = string
  default     = "internal_id"
}

variable "match_column" {
  description = "Column carrying the attribute BOTH parties share. The only value in common."
  type        = string
  default     = "email_sha256"
}

variable "match_type" {
  description = "Entity Resolution field type for match_column, e.g. EMAIL_ADDRESS, PHONE_NUMBER, NAME."
  type        = string
  default     = "EMAIL_ADDRESS"
}

variable "match_key" {
  description = <<-EOT
    Logical name for the shared attribute. Must be IDENTICAL on both sides — it is
    what ties the two namespaces' rules together, and ../mapping names it in
    match_keys.
  EOT
  type        = string
  default     = "email"
}

variable "hashed" {
  description = <<-EOT
    The column already holds a digest, so Entity Resolution must not normalise or
    re-hash it.

    Set false only if you are handing over raw values, which is rarely what anyone
    wants in a clean room.
  EOT
  type        = bool
  default     = true
}

variable "propagation_seconds" {
  description = <<-EOT
    Wait after creating the Entity Resolution service role, before Entity Resolution
    is asked to assume it.

    A TARGET namespace builds a matching workflow immediately, and IAM has not
    always propagated: without the wait that call fails with a bare AccessDenied and
    an identical re-apply succeeds. Raise it if you still see one.
  EOT
  type        = number
  default     = 30
}
