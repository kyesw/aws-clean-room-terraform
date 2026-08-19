# Echoed back purely so the scripts in cli/ can derive everything from
# `terraform output` and never hardcode an account, Region or profile. Not secrets.
output "aws_profile" {
  description = "Profile this root was applied with. Used by cli/."
  value       = var.profile
}

output "aws_region" {
  description = "Region this root was applied in. Used by cli/."
  value       = var.region
}

output "audience_output_s3_uri" {
  description = "Where the lookalike segment will be written. Used by cli/2-configure.sh."
  value       = "s3://${var.bucket}/lookalike-output/"
}

output "kms_key_arn" {
  description = "Key protecting the data, or null for SSE-S3. Used by cli/0-output-role.sh."
  value       = length(var.kms_key_arns) > 0 ? var.kms_key_arns[0] : null
}

# Echoed so cli/3-associate.sh and cli/status.sh can default to it. Read by no
# resource in this root — see the variable's own description.
output "membership_id" {
  description = "Membership the configured model gets associated to, if set."
  value       = var.membership_id
}

output "training_dataset_arn" {
  description = "The registered population. Feeds create-audience-model."
  value       = module.ml_training_dataset.arn
}

output "training_dataset_role_arn" {
  description = "Role Clean Rooms ML assumes to read the training data."
  value       = module.ml_training_dataset.role_arn
}

# The operational chain lives in cli/ as runnable scripts rather than as a wall of
# text here: it is six steps long, two of them poll for hours, one runs in the other
# party's account, and a heredoc can be copied but not executed. This output just
# points at it.
output "next_steps" {
  description = "Where the non-Terraform half of lookalike modelling lives."
  value       = <<-EOT
    Terraform's part is done: the training population is registered as
    ${module.ml_training_dataset.arn}

    Everything else has no CloudFormation resource type, so it is CLI. Run, in order:

      cd cli
      ./0-output-role.sh                      # role that writes segments to S3
      ./1-train.sh                            # HOURS. ^C safe; ./status.sh resumes
      ./2-configure.sh  <audienceModelArn>    # disclosure settings; still private
      ./3-associate.sh  <configuredModelArn>  # first step the partner can see

    Then the SEED party, in their own account, runs ./4-generate.sh, and the model
    owner exports with ./5-export.sh. ./retrain.sh swaps in a retrained model
    without disturbing the partner's association.

    ./status.sh shows what exists at any point. See cli/README.md for what each
    step decides and what it discloses.
  EOT
}
