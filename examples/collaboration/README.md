# Split accounts — joining an existing collaboration

Two independently applied root modules, each with its own credentials and its own
state file. This is the realistic shape when the two accounts belong to different
teams or different organisations, and it is what you need in order to test
"account A already has a collaboration, account B joins it".

```
creator/     apply first, in the creator's account
member/      apply second, in the member's account
jobs/        PySpark sources, read by whichever side runs a job
```

ID mapping is **not** here. It lives in `../id-mapping/`, a peer of this directory,
because almost none of it shares the collaboration's lifecycle — only the namespace
*association* is collaboration-scoped, and a matching workflow has to be populated
once, so losing it to a `terraform destroy` of the collaboration is expensive.
Apply it after both roots below. Lookalike modelling is separate for the same
reason: see `../lookalike/`.

Split state is deliberate: neither party holds the other's credentials, and
neither party's `terraform apply` can reach into the other's state. That is what a
real cross-organisation collaboration looks like, and it is why the member's
connection details arrive as plain variables rather than via
`terraform_remote_state`.

## How "accepting" works

There is no accept-invitation API in Clean Rooms.

- The **invitation** is the collaboration's `members` list. Once the creator lists
  an account ID there, that account sees the collaboration under *Available to
  join* and its status is `INVITED`.
- **Accepting** is creating a membership. The moment `awscc_cleanrooms_membership`
  is created in the member's account, that member's status becomes `ACTIVE`.

So the member root does not manage — or even read — the collaboration. It only
creates resources in its own account that reference the collaboration by ID.

> **Just want to try it?** [QUICKSTART.md](QUICKSTART.md) is the copy-pasteable
> version of the minimal test below.

## Start here: test the join on its own

You do not need the Glue Data Catalog, any S3 data, or any configured tables to
prove that the invite/join mechanic works. A collaboration with zero configured
tables is valid, and the member still goes `INVITED` → `ACTIVE`.

Set `contribute_data = false` on both sides for a first run:

```bash
# creator/terraform.tfvars
profile           = "my-creator-profile"
region            = "us-east-1"
member_account_id = "222233334444"
contribute_data   = false

# member/terraform.tfvars
profile          = "my-member-profile"
region           = "us-east-1"
collaboration_id = "<from creator output>"
contribute_data  = false
```

In this mode the only Clean Rooms resources are the collaboration and the two
memberships, plus a small results bucket and IAM role on the creator side (the
creator has `CAN_RECEIVE_RESULTS`, so its result configuration is part of what is
being tested). `collaboration_id` is the single value the member needs — the
query-runner ARN and account ID only matter once there is a table to guard.

Flip both to `true`, fill in section 1 of each `terraform.tfvars` — the bucket,
Glue database, S3 prefixes and KMS key holding data each side already owns — and
re-apply. Nothing already created is replaced; the table access role, configured
tables and their associations are simply added.

## Sequence

The steps below are written for the full run. They are identical with
`contribute_data = false`, just with fewer resources.

### 1. Creator

```bash
cd creator

cat > terraform.tfvars <<'EOF'
profile           = "my-creator-profile"
region            = "us-east-1"
name_prefix       = "cr-split"
member_account_id = "222233334444"
EOF

terraform init
terraform apply
```

The creator account now holds the collaboration, its own membership, and its own
contributed table. The member shows as `INVITED`:

```bash
terraform output -raw member_status_command | bash
```

### 2. Hand over the connection details

```bash
terraform output -raw member_tfvars
```

which prints something like:

```hcl
region                      = "us-east-1"
profile                     = "<member-profile>"
name_prefix                 = "cr-split"
collaboration_id            = "a1b2c3d4-5678-90ab-cdef-EXAMPLE11111"
query_runner_account_id     = "111122223333"
query_runner_membership_id  = "a1b2c3d4-5678-90ab-cdef-EXAMPLE22222"
query_runner_membership_arn = "arn:aws:cleanrooms:us-east-1:111122223333:membership/a1b2c3d4-..."
result_receiver_account_ids = ["111122223333"]
```

None of these are secrets — account IDs and ARNs are safe to email. In a
single-team setup you could read them from the creator's state with
`terraform_remote_state` instead, but two organisations will not share a backend.

### 3. Member

```bash
cd ../member

terraform output ... > terraform.tfvars   # paste the block above, set your profile

terraform init
terraform apply
```

The membership is created, the member flips to `ACTIVE`, and its transactions
table is associated and ready to query.

### 4. Confirm

From either account:

```bash
cd ../creator && terraform output -raw member_status_command | bash
```

Both members should now report `ACTIVE`.

## If you were invited out of band

If the collaboration was created in the console, or by someone else's Terraform,
you only need the collaboration ID:

```bash
aws cleanrooms list-collaborations --member-status INVITED
```

Then set `collaboration_id` and `query_runner_account_id` (the creator's account,
visible via `aws cleanrooms list-members`) and apply `member/`. Leave
`query_runner_membership_arn` and `query_runner_membership_id` null — the table
access role falls back to a trust policy scoped to
`arn:aws:cleanrooms:<region>:<creator-account>:membership/*`, which is slightly
broader but derivable without the creator's help.

Set `verify_collaboration = true` to have Terraform read the collaboration before
joining, so a plan fails rather than an apply if you were given the wrong ID. It
is off by default because Cloud Control's read path for a collaboration you did
not create can be denied depending on your permissions; the
`verify_collaboration_command` output always works.

## Things that will trip up the member apply

**Not invited.** `CreateMembership` fails if this account is not in the members
list. The creator must add it first, and through Terraform that means the
collaboration is *replaced* — plan the member list before the first apply. The
service does allow a live roster change out of band; see the note on change
requests in [Things that will bite you](../../doc/gotchas.md).

**Payment mismatch.** `payment_configuration` must mirror exactly what the
creator assigned to this member. Here the creator kept query compute
responsibility, so the member passes `null`. If the creator had made the member
pay, the member must accept that explicitly or membership creation fails.

**Wrong Region.** The collaboration, the Glue database and the S3 data must all
be in the same Region.

**Results config without the ability.** Setting `results` when the creator did not
grant `CAN_RECEIVE_RESULTS` is rejected. Conversely, a member who *can* only
receive results is required to supply one.

## Tearing down

**[Tearing down](../../doc/teardown.md) is the full, verified order** — including the
things Terraform does not track at all, which have to go first. Read it before you
destroy anything you care about. What follows is only the part specific to these two
roots.

The creator needs one manual step. Clean Rooms will not delete the creator's own
membership while the collaboration exists; deleting the *collaboration* is what
releases it. Terraform always destroys the membership first, because it references
the collaboration ID, so a plain `terraform destroy` on the creator fails with:

```
Cannot delete membership for the creator of the collaboration
while their membership is still ACTIVE.
```

Delete the collaboration first and Terraform reconciles the rest:

```bash
# 1. Member side, if it joined
cd examples/collaboration/member && terraform destroy

# 2. Creator: release the collaboration, then destroy
cd ../creator
aws cleanrooms delete-collaboration \
  --profile my-creator-profile \
  --region us-east-1 \
  --collaboration-identifier "$(terraform output -raw collaboration_id)"

terraform destroy
```

After the collaboration is gone the membership reports `COLLABORATION_DELETED`
and deletes cleanly.

Destroying also removes the account's Clean Rooms service-linked role, which
takes about 10 seconds. It is recreated on the next apply.
