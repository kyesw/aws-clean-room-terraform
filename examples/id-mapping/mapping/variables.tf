variable "region" {
  description = "Region of the collaboration and both ID namespaces. All three must agree."
  type        = string
  default     = "us-east-1"
}

variable "profile" {
  description = "AWS CLI profile for the member who can query."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for the workflow and mapping table names. Match the collaboration's."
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

# --- From the two collaboration roots ----------------------------------------
#
#   cd ../creator && terraform output -raw id_mapping_tfvars
#   cd ../member  && terraform output -raw id_namespace_arn
#
# Whichever side is TARGET, its namespace ARN is the one that has to be fetched
# from the other account by hand — that is the whole reason this root exists.

variable "membership_id" {
  description = <<-EOT
    Membership the mapping table belongs to: the member who can query.

    From the creator's output, since the creator is the query runner in these
    examples: terraform output -raw membership_id
  EOT
  type        = string
}

variable "source_namespace_arn" {
  description = <<-EOT
    Entity Resolution ID namespace of type SOURCE — the IDs to translate from.

    Required unless create_workflow is false.
  EOT
  type        = string
  default     = null
}

variable "target_namespace_arn" {
  description = <<-EOT
    Entity Resolution ID namespace of type TARGET — the IDs they resolve into.
    Normally in the other account.

    Required unless create_workflow is false.
  EOT
  type        = string
  default     = null
}

# --- Where the mapping job writes -------------------------------------------

variable "output_bucket" {
  description = <<-EOT
    Bucket the mapping job writes resolved ID pairs to. The bucket holding this
    account's identity graph is the natural home, since the output is derived
    from it and carries the same sensitivity.
  EOT
  type        = string
  default     = null
}

variable "output_s3_prefix" {
  description = "Key prefix within output_bucket for the mapping job's output."
  type        = string
  default     = "id-mapping-output"
}

variable "kms_key_arns" {
  description = "KMS keys protecting the namespaces and the output, as a list. [] for SSE-S3."
  type        = list(string)
  default     = []
}

# --- Matching behaviour ------------------------------------------------------

variable "match_keys" {
  description = <<-EOT
    The match_key values from both namespaces' mapped_input_fields — the attribute
    both parties share, e.g. a hashed email. One rule is generated per key, and
    they must agree with what the namespaces declared.
  EOT
  type        = list(string)
  default     = ["email"]
}

variable "rule_definition_type" {
  description = <<-EOT
    Whose namespace rules the workflow uses: SOURCE or TARGET.

    Must be a type BOTH namespaces offer in their rule_definition_types, which is
    why the collaboration roots declare ["SOURCE", "TARGET"] by default. A
    mismatch fails with "Invalid ruleDefinitionType <x> in IdMapping
    RuleBasedConfig".
  EOT
  type        = string
  default     = "TARGET"

  validation {
    condition     = contains(["SOURCE", "TARGET"], var.rule_definition_type)
    error_message = "rule_definition_type must be SOURCE or TARGET."
  }
}

variable "attribute_matching_model" {
  description = "ONE_TO_ONE compares fields pairwise; MANY_TO_MANY compares across groups."
  type        = string
  default     = "MANY_TO_MANY"
}

variable "record_matching_model" {
  description = <<-EOT
    Must be one the namespaces declared in record_matching_models, or the workflow
    fails with "Invalid recordMatchingModel <x> in IdMapping RuleBasedConfig".

    MANY_SOURCE_TO_ONE_TARGET lets several source IDs collapse onto one target,
    which is what modules/id-namespace-association declares.
  EOT
  type        = string
  default     = "MANY_SOURCE_TO_ONE_TARGET"
}

# --- Bring your own workflow -------------------------------------------------

variable "create_workflow" {
  description = <<-EOT
    Build the Entity Resolution ID mapping workflow here.

    Set false and supply workflow_arn to point the mapping table at a workflow you
    already own, or one created outside Terraform.
  EOT
  type        = bool
  default     = true

  validation {
    condition     = var.create_workflow || var.workflow_arn != null
    error_message = "create_workflow = false requires workflow_arn."
  }

  # Without this the failure is a null-deref from inside
  # modules/id-mapping-workflow, which says nothing about the actual mistake.
  validation {
    condition = !var.create_workflow || alltrue([
      var.source_namespace_arn != null,
      var.target_namespace_arn != null,
      var.output_bucket != null,
    ])
    error_message = "create_workflow = true requires source_namespace_arn, target_namespace_arn and output_bucket. Get them from: cd ../creator && terraform output -raw id_mapping_tfvars, and cd ../member && terraform output -raw id_namespace_arn."
  }
}

variable "workflow_arn" {
  description = "Existing ID mapping workflow. Required when create_workflow is false."
  type        = string
  default     = null
}

variable "mapping_table_name" {
  description = "Name of the Clean Rooms ID mapping table. Defaults to <name_prefix>-id-mapping."
  type        = string
  default     = null
}

variable "propagation_seconds" {
  description = <<-EOT
    Wait after creating the service role, before Entity Resolution is asked to
    assume it. Raise it if the apply fails with AccessDenied on the role.
  EOT
  type        = number
  default     = 30
}
