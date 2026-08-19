output "id" {
  description = "ID mapping table identifier."
  value       = awscc_cleanrooms_id_mapping_table.this.id_mapping_table_identifier
}

output "arn" {
  description = "ID mapping table ARN."
  value       = awscc_cleanrooms_id_mapping_table.this.arn
}

output "input_source" {
  description = "Resolved input sources for the mapping table."
  value       = awscc_cleanrooms_id_mapping_table.this.input_reference_properties
}
