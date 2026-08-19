output "arn" {
  description = "Role ARN, whether created here or supplied. Pass as role_arn on a configured table association."
  value       = local.role_arn

  # Forces consumers to wait for IAM propagation before Clean Rooms assumes it.
  depends_on = [time_sleep.propagation]
}

output "name" {
  description = "Role name, or null when an existing role was supplied."
  value       = try(aws_iam_role.this[0].name, null)
}
