output "id" {
  description = "Analysis template identifier."
  value       = awscc_cleanrooms_analysis_template.this.analysis_template_identifier
}

output "arn" {
  description = <<-EOT
    Analysis template ARN. This is what data providers list in a custom analysis
    rule's allowed_analyses to approve the template.
  EOT
  value       = awscc_cleanrooms_analysis_template.this.arn
}

output "referenced_tables" {
  description = "Tables the service parsed out of the template body."
  value       = try(awscc_cleanrooms_analysis_template.this.schema.referenced_tables, null)
}
