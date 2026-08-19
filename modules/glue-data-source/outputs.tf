output "bucket_name" {
  description = "Name of the data bucket."
  value       = aws_s3_bucket.this.id
}

output "bucket_arn" {
  description = "ARN of the data bucket."
  value       = aws_s3_bucket.this.arn
}

output "kms_key_arn" {
  description = "KMS key protecting the data, or null when SSE-S3 is used."
  value       = local.kms_key_arn
}

output "kms_key_arns" {
  description = <<-EOT
    The KMS key as a single element list, or [] for SSE-S3. Pass this to modules
    that gate an IAM statement on encryption — the list length is known during
    plan even though the ARN is not.
  EOT
  value       = local.kms_key_arns
}

output "database_name" {
  description = "Glue database name."
  value       = aws_glue_catalog_database.this.name
}


output "table_names" {
  description = "Names of every Glue table created."
  value       = sort(keys(local.tables))
}

output "prefix_by_table" {
  description = "S3 prefix each table reads, keyed by table name. Feed to modules/data-upload."
  value       = { for k, t in local.tables : k => t.prefix }
}

output "data_prefixes" {
  description = "Every prefix, for the table access role's s3:GetObject grants."
  value       = sort([for k, t in local.tables : t.prefix])
}

output "table_locations" {
  description = "S3 location of each table."
  value       = { for k, t in local.tables : k => "s3://${local.bucket_name}/${t.prefix}/" }
}

output "column_names_by_table" {
  description = "Column names per table, convenient for allowed_columns."
  value       = { for k, t in local.tables : k => [for c in t.columns : c.name] }
}
