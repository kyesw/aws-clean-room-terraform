output "id" {
  description = "Configured table identifier. Pass to a configured table association."
  value       = awscc_cleanrooms_configured_table.this.configured_table_identifier
}

output "arn" {
  description = "Configured table ARN."
  value       = awscc_cleanrooms_configured_table.this.arn
}

output "analysis_rule_type" {
  description = "Which analysis rule was applied, or null if none."
  value       = local.rule_type
}

output "differential_privacy_enabled" {
  description = "True when the custom rule declared a differential privacy user identifier column."
  value       = try(length(var.custom_rule.differential_privacy_columns) > 0, false)
}
