output "membership_id" {
  description = "This member's membership ID. Its existence is what makes the member Active."
  value       = module.membership.id
}

output "membership_arn" {
  description = "This member's membership ARN."
  value       = module.membership.arn
}

output "collaboration_arn" {
  description = "ARN of the collaboration that was joined."
  value       = module.membership.collaboration_arn
}

output "collaboration_creator_account_id" {
  description = "Account that created the collaboration, read back from the membership."
  value       = module.membership.collaboration_creator_account_id
}

output "associated_table_names" {
  description = "Names the query runner references in SQL, one per configured table."
  value       = sort([for k, m in module.configured_table_association : m.name])
}

output "configured_table_ids" {
  description = "Configured table identifiers, keyed by association name."
  value       = { for k, m in module.configured_table : k => m.id }
}

output "verify_collaboration_command" {
  description = "Inspect the collaboration and its members from this account."
  value       = <<-CMD
    aws cleanrooms get-collaboration \
      --profile ${var.profile} \
      --region ${var.region} \
      --collaboration-identifier ${var.collaboration_id}

    aws cleanrooms list-members \
      --profile ${var.profile} \
      --region ${var.region} \
      --collaboration-identifier ${var.collaboration_id}
  CMD
}

output "list_invitations_command" {
  description = "List collaborations this account has been invited to but not yet joined."
  value       = <<-CMD
    aws cleanrooms list-collaborations \
      --profile ${var.profile} \
      --region ${var.region} \
      --member-status INVITED
  CMD
}

output "results_bucket" {
  description = "Bucket receiving results, or null when results are disabled."
  value       = local.results_bucket
}

output "analysis_template_arns" {
  description = "Templates authored by this membership, keyed by name. Empty unless analysis_templates is set."
  value       = { for k, m in module.analysis_template : k => m.arn }
}

output "privacy_budget_template_arn" {
  description = "Differential privacy policy, or null when disabled."
  value       = try(module.privacy_budget[0].arn, null)
}



