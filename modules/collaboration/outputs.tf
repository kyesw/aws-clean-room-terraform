output "id" {
  description = "Collaboration identifier (UUID). Members need this to create a membership."
  value       = awscc_cleanrooms_collaboration.this.collaboration_identifier
}

output "arn" {
  description = "Collaboration ARN."
  value       = awscc_cleanrooms_collaboration.this.arn
}

output "member_account_ids" {
  description = "Account IDs of the invited members."
  value       = [for m in var.members : m.account_id]
}
