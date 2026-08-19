output "arn" {
  description = "Training dataset ARN."
  value       = awscc_cleanroomsml_training_dataset.this.training_dataset_arn
}

output "status" {
  description = "Training dataset status."
  value       = awscc_cleanroomsml_training_dataset.this.status
}

output "role_arn" {
  description = "Service role used to read the training data."
  value       = local.role_arn
}
