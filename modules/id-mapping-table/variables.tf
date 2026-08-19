variable "name" {
  description = "Name of the ID mapping table."
  type        = string
}

variable "description" {
  description = "Description of the ID mapping table."
  type        = string
  default     = null
}

variable "membership_id" {
  description = "Membership of the member who can query."
  type        = string
}

variable "input_reference_arn" {
  description = <<-EOT
    ARN of the AWS Entity Resolution ID mapping workflow backing this table.
    Available only after both the source and target ID namespace associations
    exist in the collaboration.
  EOT
  type        = string
}

variable "manage_resource_policies" {
  description = "Let Clean Rooms manage resource policies on the referenced workflow."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "Customer managed KMS key for the ID mapping table."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to the ID mapping table."
  type        = map(string)
  default     = {}
}
