variable "bucket" {
  description = "Destination S3 bucket name."
  type        = string
}

variable "prefix" {
  description = <<-EOT
    Key prefix to upload under. Should match the data_prefix of the Glue table
    that reads these objects — Clean Rooms requires the table location to be a
    prefix, not a single object.
  EOT
  type        = string
  default     = "data"
}

variable "files" {
  description = <<-EOT
    Objects to upload from disk, as a map of key (relative to prefix) to local
    file path:

      { "job.py" = "$${path.root}/../jobs/overlap.py" }

    Editing a file changes its hash, so the next apply re-uploads it. That does
    not disturb the Glue table or any configured table built on it.
  EOT
  type        = map(string)
  default     = {}
}

variable "inline_objects" {
  description = <<-EOT
    Objects to upload from inline strings, as a map of key (relative to prefix)
    to content. Useful for small fixtures; prefer `files` for anything real.
  EOT
  type        = map(string)
  default     = {}
}

variable "kms_key_arns" {
  description = <<-EOT
    KMS key to encrypt the objects with, as a single element list, or [] to rely
    on the bucket default.

    A list rather than a nullable string so its length is known during plan: the
    key is usually created in the same run, making its ARN unknown.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.kms_key_arns) <= 1
    error_message = "At most one KMS key can encrypt the uploaded objects."
  }
}

variable "content_type" {
  description = "Content type applied to inline objects."
  type        = string
  default     = "text/csv"
}
