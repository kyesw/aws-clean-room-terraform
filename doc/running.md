# Running the example

Two applies to stand up a collaboration; three more only if you need ID mapping.
Each has its own credentials and its own state.

Below is the rehearsal: you drive both sides. In a real collaboration you run only
your own step and wait for the other party to run theirs — the ordering and the
values handed over are identical either way.

[Lookalike modelling](lookalike.md) is a separate lifecycle and appears nowhere in
this order. It can be applied at any point, and should be applied early if you want
it, because training takes hours.

**1. Creator** — creates the collaboration and invites the member account.

```bash
cd examples/collaboration/creator
cp terraform.tfvars.example terraform.tfvars
# edit section 1: profile, region, member_account_id, and where your data lives

terraform init
terraform apply

terraform output -raw member_tfvars     # hand this to the member account
```

**2. Member** — creating the membership *is* accepting the invitation; there is no
separate accept API.

```bash
cd ../member
cp terraform.tfvars.example terraform.tfvars
# paste in member_tfvars from step 1, then set where this account's data lives

terraform init
terraform apply
```

The collaboration is now queryable by whichever side holds `CAN_QUERY` — the
creator, in the shipped defaults. `terraform output member_status_command` confirms
the member went Active, and `associated_table_names` gives the names to write in the
SQL. Running the query itself is the section at the end of this page.

**3. ID mapping** (skip unless the two parties have no shared join key)

Three applies, but the first two are independent of each other — each side
registers its own namespace and neither touches the other account.

```bash
# Each side, in parallel. Agree SOURCE vs TARGET first: a collaboration needs
# exactly one of each.
cd ../../id-mapping/creator                # and ../member, with the other profile
cp terraform.tfvars.example terraform.tfvars
# membership_id from step 1; then point it at your own identity graph
terraform init && terraform apply
terraform output -raw mapping_tfvars

# Then, applied by whichever side can query — the mapping table hangs off its
# membership. Needs the OTHER side's namespace ARN, which is why it comes last.
cd ../mapping
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply
terraform output -raw populate_command  # creating the workflow does not run it
```

Each side edits one annotated `terraform.tfvars` and nothing else. Everything
beyond the required first section — a second table, PySpark, differential privacy,
ID mapping — is a matter of uncommenting an example in that file. Nothing is
hardcoded.

## Running a query

Terraform stops here. A query is an operation, not a resource, so
`StartProtectedQuery` has no Terraform or CloudFormation representation and there is
nothing to `apply`. If you have no console access, use
[`examples/client/`](../examples/client/) — the same six operations in Python and in
Java, one file each, no framework:

```bash
export AWS_PROFILE=... AWS_REGION=...
python3 examples/client/python/cleanrooms_client.py discover
python3 examples/client/python/cleanrooms_client.py sql "SELECT ..."
```

Start with `discover`: it prints your membership, your abilities, where results
land, the table names your SQL may reference, and which analysis templates exist —
none of which is guessable. Its README covers the traps, of which the two that cost
the most time are that **the name in your SQL is the configured table association
name**, and that **analysis templates only work on `CUSTOM`-rule tables**.
