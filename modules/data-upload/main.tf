terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

locals {
  prefix = trim(var.prefix, "/")

  kms_key_arn = length(var.kms_key_arns) > 0 ? var.kms_key_arns[0] : null
}

# Files from disk. Keys are static, so for_each resolves during plan even though
# the bucket name and KMS ARN are not known until apply.
resource "aws_s3_object" "file" {
  for_each = var.files

  bucket = var.bucket
  key    = local.prefix == "" ? each.key : "${local.prefix}/${each.key}"
  source = each.value

  # source_hash, not etag: an SSE-KMS object has no MD5 etag, and the provider
  # rejects etag alongside kms_key_id. Both detect local edits and re-upload.
  source_hash = filemd5(each.value)

  kms_key_id = local.kms_key_arn
}

# Inline content, for fixtures too small to be worth a file on disk.
resource "aws_s3_object" "inline" {
  for_each = var.inline_objects

  bucket       = var.bucket
  key          = local.prefix == "" ? each.key : "${local.prefix}/${each.key}"
  content      = each.value
  content_type = var.content_type

  kms_key_id = local.kms_key_arn
}
