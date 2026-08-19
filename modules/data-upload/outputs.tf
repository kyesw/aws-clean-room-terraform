output "keys" {
  description = "Keys of every uploaded object."
  value       = concat(values(aws_s3_object.file)[*].key, values(aws_s3_object.inline)[*].key)
}

output "s3_uri" {
  description = "S3 URI of the prefix the objects were uploaded under, matching the Glue table location."
  value       = "s3://${var.bucket}/${local.prefix}/"
}
