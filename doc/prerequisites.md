# Prerequisites

**Tooling**

- Terraform >= 1.9. The roots use cross-variable validation, which is 1.9+.
- No provider installs by hand: `terraform init` pulls `awscc` (every Clean Rooms
  resource), `aws` (S3, Glue, IAM, KMS, Lake Formation, ECR) and `time`.

**Accounts**

- To rehearse both sides: two AWS accounts you control. For a real collaboration:
  your own account, plus the other party's 12-digit account ID.
- One Region, used by both sides. A collaboration does not span Regions.
- A credential path per account you apply — the examples use a named CLI profile,
  set by `profile` in that root's tfvars. Swap it in `providers.tf` for whatever
  you use.
- Each side needs permission, *in its own account only*, to create IAM roles, S3
  buckets, Glue resources, Clean Rooms resources and (for ID mapping) Entity
  Resolution resources. Nothing crosses an account boundary except the
  collaboration invitation.
- `AWSServiceRoleForAWSCleanRooms` must exist. `modules/membership` creates it by
  default; set `bootstrap.create_service_linked_role = false` if the account
  already has it.

**Data**

Your data stays where it is — Clean Rooms reads it in place, and these roots
never create or move it. Each contributing side needs, before it applies:

- an S3 bucket holding the data,
- a Glue database and a Glue table per dataset,
- **one S3 prefix per table** (a Clean Rooms table location is a prefix, not an
  object, so two tables cannot share one),
- optionally a KMS key protecting it.

Pass those as `bucket`, `database_name`, `data_prefixes` and `kms_key_arns`. If
the catalog entries do not exist yet, `modules/glue-data-source` builds them in
the shape Clean Rooms expects.
