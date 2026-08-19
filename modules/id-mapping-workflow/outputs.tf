output "arn" {
  description = "Workflow ARN. Pass as input_reference_arn on modules/id-mapping-table."
  value       = awscc_entityresolution_id_mapping_workflow.this.workflow_arn
}

output "name" {
  description = "Workflow name, for start-id-mapping-job."
  value       = awscc_entityresolution_id_mapping_workflow.this.workflow_name
}

output "role_arn" {
  description = "Service role the job runs as."
  value       = local.role_arn
}
