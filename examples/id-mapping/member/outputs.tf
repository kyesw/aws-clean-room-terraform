output "id_namespace_arn" {
  description = <<-EOT
    The Entity Resolution ID namespace.

    Note it is derived from the NAME, not generated — so it survives a teardown and
    rebuild unchanged, which is why ../mapping usually needs no edit after one.
  EOT
  value       = module.id_namespace.id_namespace_arn
}

output "id_namespace_association_arn" {
  description = "The Clean Rooms association. The only collaboration-scoped resource in this root."
  value       = module.id_namespace.association_arn
}

output "matching_workflow_arn" {
  description = <<-EOT
    The canonicalising matching workflow, or null unless namespace_type = TARGET.

    A TARGET needs this as its input source rather than a Glue table. Neither the
    CloudFormation schema nor the API reference says so.
  EOT
  value       = module.id_namespace.matching_workflow_arn
}

output "namespace_type" {
  description = "SOURCE or TARGET, echoed so ../mapping can be assembled without guessing."
  value       = var.namespace_type
}

# Everything ../mapping needs from this side, ready to paste. The one value it
# cannot get from here is the OTHER party's namespace ARN — that is the whole
# reason ../mapping is a separate, later root.
output "mapping_tfvars" {
  description = "Paste into ../mapping/terraform.tfvars, then add the other side's namespace ARN."
  value       = <<-TFVARS
    profile     = "${var.profile}"
    region      = "${var.region}"
    name_prefix = "${var.name_prefix}"

    # The mapping table hangs off the querying membership, so apply ../mapping with
    # whichever account can query.
    membership_id = "${var.membership_id}"

    ${var.namespace_type == "SOURCE" ? "source_namespace_arn" : "target_namespace_arn"} = "${module.id_namespace.id_namespace_arn}"

    # From the OTHER account:
    #   terraform output -raw id_namespace_arn
    ${var.namespace_type == "SOURCE" ? "target_namespace_arn" : "source_namespace_arn"} = "<the other side's id_namespace_arn>"

    # Where the mapping job writes. The identity bucket is the natural home: the
    # output is derived from the identity graph and carries the same sensitivity.
    output_bucket = "${var.identity_bucket}"
    kms_key_arns  = ${jsonencode(var.identity_kms_key_arns)}

    # Must equal match_key on BOTH sides.
    match_keys = ${jsonencode([var.match_key])}
  TFVARS
}
