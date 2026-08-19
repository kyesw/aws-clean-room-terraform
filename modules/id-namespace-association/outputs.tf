output "id_namespace_arn" {
  description = "ARN of the Entity Resolution ID namespace."
  value       = local.namespace_arn
}

output "association_arn" {
  description = "ARN of the Clean Rooms ID namespace association."
  value       = aws_cloudformation_stack.association.outputs["Arn"]
}

output "association_id" {
  description = "Identifier of the Clean Rooms ID namespace association."
  value       = aws_cloudformation_stack.association.outputs["Identifier"]
}

output "collaboration_arn" {
  description = "Collaboration the namespace was associated to."
  value       = aws_cloudformation_stack.association.outputs["CollaborationArn"]
}

output "role_arn" {
  description = "Entity Resolution service role in use."
  value       = local.role_arn
}

output "schema_name" {
  description = "Entity Resolution schema mapping name in use."
  value       = local.schema_name
}

output "matching_workflow_arn" {
  description = "Matching workflow ARN, or null for a SOURCE namespace."
  value       = try(awscc_entityresolution_matching_workflow.this[0].workflow_arn, null)
}
