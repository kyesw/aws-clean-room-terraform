output "id" {
  description = "Configured table association identifier."
  value       = awscc_cleanrooms_configured_table_association.this.configured_table_association_identifier
}

output "arn" {
  description = "Configured table association ARN."
  value       = awscc_cleanrooms_configured_table_association.this.arn
}

output "name" {
  description = "Association name, which is how the table is referenced in queries."
  value       = awscc_cleanrooms_configured_table_association.this.name
}
