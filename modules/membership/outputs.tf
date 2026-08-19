output "id" {
  description = "Membership identifier (UUID). Needed to create configured table associations, analysis templates and privacy budget templates."
  value       = awscc_cleanrooms_membership.this.membership_identifier
}

output "arn" {
  description = "Membership ARN. Use this in the trust policy of table access roles."
  value       = awscc_cleanrooms_membership.this.arn
}

output "collaboration_arn" {
  description = "ARN of the collaboration this membership belongs to."
  value       = awscc_cleanrooms_membership.this.collaboration_arn
}

output "collaboration_creator_account_id" {
  description = "Account that created the collaboration."
  value       = awscc_cleanrooms_membership.this.collaboration_creator_account_id
}

output "results_role_arn" {
  description = "ARN of the role Clean Rooms uses to write results, whether created here or supplied."
  value       = local.results_role_arn
}
