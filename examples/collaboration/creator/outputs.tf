output "collaboration_id" {
  description = "Collaboration identifier. The member needs this to join."
  value       = module.collaboration.id
}

output "collaboration_arn" {
  description = "Collaboration ARN."
  value       = module.collaboration.arn
}

output "membership_id" {
  description = "Creator's membership ID. Also the query runner ID the member's trust policy matches on."
  value       = module.membership.id
}

output "membership_arn" {
  description = "Creator's membership ARN. Share with the member for the tightest trust policy."
  value       = module.membership.arn
}

output "account_id" {
  description = "Creator account ID."
  value       = data.aws_caller_identity.current.account_id
}

output "results_bucket" {
  description = "Bucket receiving query results, or null when results are disabled."
  value       = local.results_bucket
}

# Everything the member needs, ready to paste. In a real cross-organisation
# setup these values are shared out of band — none of them are secrets.
output "member_tfvars" {
  description = "Paste into examples/collaboration/member/terraform.tfvars."
  value       = <<-TFVARS
    region                       = "${var.region}"
    profile                      = "<member-profile>"
    name_prefix                  = "${var.name_prefix}"
    collaboration_id             = "${module.collaboration.id}"
    query_runner_account_id      = "${data.aws_caller_identity.current.account_id}"
    query_runner_membership_id   = "${module.membership.id}"
    query_runner_membership_arn  = "${module.membership.arn}"
    result_receiver_account_ids  = ["${data.aws_caller_identity.current.account_id}"]
  TFVARS
}

output "member_status_command" {
  description = "Watch the member go from Invited to Active once they apply the member root."
  value       = <<-CMD
    aws cleanrooms list-members \
      --profile ${var.profile} \
      --region ${var.region} \
      --collaboration-identifier ${module.collaboration.id} \
      --query 'memberSummaries[].{account:accountId,status:status,abilities:abilities}'
  CMD
}

output "associated_table_names" {
  description = "Names the query runner references in SQL, one per configured table."
  value       = sort([for k, m in module.configured_table_association : m.name])
}

output "configured_table_ids" {
  description = "Configured table identifiers, keyed by association name."
  value       = { for k, m in module.configured_table : k => m.id }
}

output "analysis_template_arns" {
  description = <<-EOT
    Template ARNs keyed by name. Share these with data providers so they can name
    them in a CUSTOM analysis rule's allowed_analyses.
  EOT
  value       = { for k, m in module.analysis_template : k => m.arn }
}

output "analysis_template_formats" {
  description = "Format of each template, to confirm SQL and PySpark coexist."
  value       = { for k, t in var.analysis_templates : k => t.format }
}

output "privacy_budget_template_arn" {
  description = "Differential privacy policy, or null when disabled."
  value       = try(module.privacy_budget[0].arn, null)
}



