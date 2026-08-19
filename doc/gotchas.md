# Things that will bite you

**Ordering within a collaboration.** A configured table association needs a
membership, and a membership needs the collaboration. The examples express this
through references, so a single `apply` works.

**The member list is immutable to Terraform.** Changing `members` forces
replacement of the collaboration *and* every membership beneath it. Plan member
lists up front.

The *service* is less strict: `CreateCollaborationChangeRequest` can add members,
change abilities, and reassign payers on a live collaboration, subject to approval
by all members (or to `auto_approved_change_types`). Two caveats — only the
creator may submit one, and `CAN_QUERY` and `CAN_RUN_JOB` cannot be granted this
way. There is no CloudFormation or Terraform resource for change requests, so
using them means going out of band, and Terraform will then see the added member
as drift and want to replace the collaboration. If you expect the roster to grow,
either invite the accounts up front or plan to `terraform import`/ignore changes
on `members`.

**One analysis rule per configured table.** To expose one dataset under two rules,
create two configured tables over the same Glue table — that is the documented
approach, and the commented `customers_overlap` entry in the creator's
tfvars does exactly that.

**Analysis template names reject hyphens.** Letters, digits, underscores, and
spaces only. `modules/analysis-template` validates this so you find out at plan
time rather than mid-apply.

**A DP table is unqueryable until a privacy budget template exists.** Applying the
configured table alone leaves it showing "Not ready" in the console.

**Association analysis rules are not optional in practice.** Until an association
carries an analysis rule matching its configured table's rule type, the table
cannot be queried.

**Glue table locations must be prefixes, not objects.** `glue-data-source` builds
`s3://bucket/prefix/`; pointing at a single file fails at query time, not at
apply time.

**Trust policy scoping.** `table-access-role` matches both `sts:ExternalId` (which
carries the querying membership ID) and `aws:SourceArn` as two independent
statements, following the Clean Rooms confused-deputy guidance. They are
alternatives, not an AND — Clean Rooms sets one or the other depending on the
access path, so combining them into one statement denies legitimate calls.

The results role in `modules/membership` is deliberately scoped to
`membership/*` within its own account rather than to one membership ID. Narrowing
it further would deadlock: the membership needs the role ARN for its result
configuration, and the role would need the membership ID for its trust policy.

**An empty list of ARNs makes an invalid IAM policy, not a narrower one.**
`aws_iam_policy_document` renders a statement whose `resources` is `[]` with no
`Resource` key at all, and IAM rejects that with "MalformedPolicyDocument: Policy
statement must contain resources" — naming the policy, not the input you left
out. The one input that is easy to forget is `data_prefixes`, on any side that
sets `contribute_data = true`, so it now fails at plan with a message naming it.
Note that it is *checked* rather than skipped: a role that can read the Glue
metadata but not the S3 objects behind it applies perfectly cleanly and then
fails every query with `AccessDenied`, which is much harder to trace.

**Tearing down needs the collaboration deleted first**, and some of it is not
Terraform's to delete at all. See [Tearing down](teardown.md) for the verified
order.

**The service-linked role is an account-level prerequisite.** Clean Rooms will
not create a membership until `AWSServiceRoleForAWSCleanRooms` exists, and the
error is an unhelpful "Service Linked Role does not exist".
`modules/membership` creates it by default; set
`bootstrap = { create_service_linked_role = false }` in that root's tfvars when the
account already has it, or the apply fails with `EntityAlreadyExists`. Check with
`aws iam get-role --role-name AWSServiceRoleForAWSCleanRooms` — note the doubled
`AWS`, which is easy to drop and makes the check silently return "not found".

**The collaboration roster is create-only.** `members` is `ignore_changes` in
`modules/collaboration`, because awscc reports a permanent diff on optional
attributes nested inside a list and `members` forces replacement — the
combination would silently destroy a live collaboration and every membership
under it on a routine apply. Edits to `var.members` after creation do nothing;
force it with
`terraform apply -replace=module.<name>.awscc_cleanrooms_collaboration.this`.

**Payment configuration must be fully populated.** The API returns every cost
centre, defaulting unspecified ones to `false`. Sending `null` for a sub-attribute
reads back as a diff forever. The modules fill them all in for you.

**`CLEAN_ROOMS_SQL` is gone.** The analytics engine defaults to `SPARK`; the SQL
engine was withdrawn on 2025-07-16.
