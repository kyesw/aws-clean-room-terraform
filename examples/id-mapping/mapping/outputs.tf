output "id_mapping_workflow_arn" {
  description = "Entity Resolution ID mapping workflow, or the ARN supplied when create_workflow is false."
  value       = var.create_workflow ? module.id_mapping_workflow[0].arn : var.workflow_arn
}

output "id_mapping_workflow_name" {
  description = "Workflow name, for start-id-mapping-job."
  value       = try(module.id_mapping_workflow[0].name, null)
}

output "id_mapping_table_arn" {
  description = "Clean Rooms ID mapping table ARN."
  value       = module.id_mapping_table.arn
}

output "id_mapping_table_id" {
  description = "ID mapping table identifier."
  value       = module.id_mapping_table.id
}

# Creating the workflow does not run it. Populating the mapping table is a runtime
# operation with no CloudFormation or Terraform representation, so it is a command
# rather than a resource.
output "populate_command" {
  description = "Run the mapping job, then re-run it whenever either identity graph changes."
  value = try(<<-CMD
    aws entityresolution start-id-mapping-job \
      --profile ${var.profile} \
      --region ${var.region} \
      --workflow-name ${module.id_mapping_workflow[0].name}
  CMD
  , "create_workflow = false: start the job on the workflow you supplied.")
}

output "job_status_command" {
  description = "List runs of the mapping job and their status."
  value = try(<<-CMD
    aws entityresolution list-id-mapping-jobs \
      --profile ${var.profile} \
      --region ${var.region} \
      --workflow-name ${module.id_mapping_workflow[0].name}
  CMD
  , "create_workflow = false: list jobs on the workflow you supplied.")
}
