variable "name" {
  description = "Base name for the workflow and its role. Hyphens are converted to underscores for the workflow name."
  type        = string
}

variable "source_namespace_arn" {
  description = "Entity Resolution ID namespace ARN of type SOURCE — the IDs to translate from."
  type        = string
}

variable "target_namespace_arn" {
  description = <<-EOT
    Entity Resolution ID namespace ARN of type TARGET — the IDs they resolve into.
    Usually in the other account, which is why the namespace associations must be
    created with manage_resource_policies = true.
  EOT
  type        = string
}

variable "output_bucket" {
  description = "Bucket the mapping job writes resolved pairs to."
  type        = string
}

variable "output_s3_path" {
  description = "S3 URI the mapping job writes to, e.g. s3://bucket/id-mapping-output/."
  type        = string
}

variable "kms_key_arns" {
  description = "KMS keys protecting the input namespaces and output, as a list. [] for none."
  type        = list(string)
  default     = []
}

variable "attribute_matching_model" {
  description = "ONE_TO_ONE compares fields pairwise; MANY_TO_MANY compares across groups."
  type        = string
  default     = "MANY_TO_MANY"
}

variable "record_matching_model" {
  description = <<-EOT
    Must be one the ID NAMESPACES declare in their record_matching_models. A
    mismatch fails with "Invalid recordMatchingModel <x> in IdMapping
    RuleBasedConfig" — the workflow cannot ask for a model the namespaces did not
    offer.

    MANY_SOURCE_TO_ONE_TARGET lets several source IDs collapse onto one target,
    which is the default in modules/id-namespace-association.
  EOT
  type        = string
  default     = "MANY_SOURCE_TO_ONE_TARGET"
}

variable "rule_definition_type" {
  description = "Whose namespace rules the workflow uses: SOURCE or TARGET."
  type        = string
  default     = "TARGET"
}

variable "match_keys" {
  description = <<-EOT
    The match_key values from the ID namespaces' mapped_input_fields — the
    attribute both parties share, e.g. a hashed email. One rule is generated per
    key.
  EOT
  type        = list(string)
  default     = ["email"]
}

variable "create_role" {
  description = "Create the Entity Resolution service role for the job."
  type        = bool
  default     = true
}

variable "role_arn" {
  description = "Existing role. Required when create_role is false."
  type        = string
  default     = null
}

variable "propagation_seconds" {
  description = "Wait after creating the role, before Entity Resolution is asked to assume it."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
