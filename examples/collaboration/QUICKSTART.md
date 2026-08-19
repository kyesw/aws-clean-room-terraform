# Quickstart: one account invites, another joins

Minimal test of the Clean Rooms invite/join mechanic. No Glue tables, no data, no
queries — just a collaboration and two memberships.

Expect ~2 minutes of applying and a near-zero bill.

## Before you start

You will be playing **both** parties here. That is the point of the walkthrough,
and the only reason `member/` exists in this repo — it lets you rehearse the whole
invite/join mechanic before a third party is involved.

In a real collaboration you own just one side: you apply either `creator/` or
`member/`, and the third party applies the other in their own account, with their
own credentials and their own state. They need not use this repo at all. The only
things that cross the boundary are the plain values handed over below, and none of
them are secret.

- **Two AWS accounts.** This cannot be faked with one; an account cannot invite
  itself as a member. (For a real collaboration: your own account, plus the other
  party's account ID.)
- **Two CLI profiles**, one per account:
  ```bash
  aws sts get-caller-identity --profile my-creator-profile
  aws sts get-caller-identity --profile my-member-profile
  ```
  Note the `Account` value from each — you need the member's below.
- **Permissions** in each account to create Clean Rooms resources, an S3 bucket,
  and an IAM role.
- **The same Region** for both. These steps use `us-east-1`.

## 1. Creator: create the collaboration

```bash
cd examples/collaboration/creator

cat > terraform.tfvars <<'EOF'
profile           = "my-creator-profile"
region            = "us-east-1"
name_prefix       = "cr-test"
member_account_id = "222233334444"
contribute_data   = false
EOF

terraform init
terraform apply
```

Replace `222233334444` with the member account ID. Get it right first time —
changing the member list later replaces the collaboration.

Grab the ID the member needs:

```bash
terraform output -raw collaboration_id
```

Confirm the member is invited but not yet joined:

```bash
terraform output -raw member_status_command | bash
```

```
[
  { "account": "111122223333", "status": "ACTIVE",  "abilities": ["CAN_QUERY", "CAN_RECEIVE_RESULTS"] },
  { "account": "222233334444", "status": "INVITED", "abilities": [] }
]
```

The creator is `ACTIVE` because it created its own membership. The member is
`INVITED` — that is the state you are about to change.

## 2. Member: join

```bash
cd ../member

cat > terraform.tfvars <<'EOF'
profile          = "my-member-profile"
region           = "us-east-1"
name_prefix      = "cr-test"
collaboration_id = "PASTE_COLLABORATION_ID_HERE"
contribute_data  = false
EOF

terraform init
terraform apply
```

Optional — check what you are joining before you join it:

```bash
terraform output -raw list_invitations_command | bash   # should list the collaboration
terraform output -raw verify_collaboration_command | bash
```

## 3. Confirm

```bash
cd ../creator
terraform output -raw member_status_command | bash
```

Both accounts should now be `ACTIVE`. That is the whole test: creating the
membership *is* accepting the invitation — there is no separate accept API.

## Clean up

Destroy the member first, then the creator — but the creator needs one manual
step. Clean Rooms will not delete the creator's own membership while the
collaboration exists; deleting the *collaboration* is what releases it. Terraform
always destroys the membership first, because it references the collaboration ID,
so a plain `terraform destroy` on the creator fails with:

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

This is the *minimal* teardown, and it is complete only because this walkthrough
creates nothing beyond a collaboration and two memberships. Once you have
contributed tables, ID mapping or a shared lookalike model there are earlier steps
— including things Terraform does not track at all. See
[Tearing down](../../doc/teardown.md).

## If something fails

| Symptom | Cause |
| --- | --- |
| Member apply: not found / access denied on the collaboration | The member account is not in the creator's `members` list, or you pasted the wrong `collaboration_id`. Check with `list_invitations_command`. |
| Member apply: payment configuration error | The creator assigned costs this member did not accept. The creator here keeps query compute, so the member passes `payment_configuration = null`. If the API wants it explicit, set `query_compute_is_responsible = false` in `modules/membership`. |
| Member apply: wrong Region | The collaboration only exists in the Region it was created in. Both `terraform.tfvars` must agree. |
| Creator apply: bucket name already exists | `name_prefix` collides with an existing bucket. Pick a different one. |
| `verify_collaboration = true` fails | Cloud Control's read path can be denied for a collaboration you did not create. Leave it `false` and use `verify_collaboration_command`. |
| Apply: `Service Linked Role does not exist` | The account has never used Clean Rooms. The module creates `AWSServiceRoleForAWSCleanRooms` for you; if you see this, `create_service_linked_role` was turned off. |
| Apply: `EntityAlreadyExists` on the service-linked role | It already exists in this account. Pass `create_service_linked_role = false` through to `modules/membership`. |
| Destroy: `Cannot delete membership for the creator` | Expected. Delete the collaboration first — see Clean up above. |

## Next

Set `contribute_data = true` in both `terraform.tfvars` and fill in section 1 of
each — the bucket, Glue database, S3 prefixes and KMS key for data that side
already owns. Clean Rooms reads it in place; if the Glue catalog entries do not
exist yet, `modules/glue-data-source` creates them. (Outside the rehearsal you
fill in only your own side, and ask the other party for theirs.)

That adds each side's table access role, configured tables and associations — at
which point there is something to query. The collaboration and memberships are
untouched.

The member then also needs these from the creator's output:

```bash
cd ../creator && terraform output -raw member_tfvars
```

Full detail in [README.md](README.md).
