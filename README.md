# AWS Clean Rooms — Terraform

Reusable Terraform modules for AWS Clean Rooms, covering the full configuration
surface the service exposes through infrastructure as code: collaborations,
configured tables and all three analysis rule types, differential privacy,
PySpark jobs, ID mapping via AWS Entity Resolution, and Clean Rooms ML lookalike
modelling.

Multi-account by design: each account applies its own root with its own
credentials and its own state, so neither party can reach into the other's.

## Which side you are

This is an example, so it ships *both* sides of a collaboration — that is the only
reason `examples/collaboration/member/` exists. Applying the two together, in two
accounts you control, lets you rehearse the entire scenario end to end before a
third party is involved.

In a real collaboration you are only ever **one** of the two:

- **Creator** — you own the collaboration, invite the other party and set the
  rules. You apply `examples/collaboration/creator/`.
- **Member** — you were invited. You apply `examples/collaboration/member/`.

The other side is applied by the third party, in their own account, with their own
credentials and their own state — and they need not use this repo at all. Nothing
but a handful of plain, non-secret values crosses the boundary, pasted between
tfvars (`terraform output -raw member_tfvars`). So read the root you do not own as
documentation of exactly what to ask the other party for, and what to send back.

## Which features do you need

Only the collaboration and its configured tables are mandatory. The three optional
features each carry real cost, so decide against them deliberately rather than by
default.

| | Use it when | Skip it when |
|---|---|---|
| **Differential privacy** | you contribute personal data and need a provable, *cumulative* guarantee that no individual can be identified — across every query, not one at a time | aggregation thresholds, allowed-column lists and disallowed output columns already give you enough. This is the common case |
| **ID mapping** | the two parties identify people by their own internal IDs and share no common key | you already share a key — a hashed email, a shared ad ID. Then just join on it, and skip all of `examples/id-mapping/` |
| **Lookalike modelling** | you want to find *more* people resembling a small seed list the other party supplies | you are measuring overlap, reach, frequency or attribution across the two datasets. That is ordinary SQL |

What each costs you:

- **Differential privacy** only works under the `CUSTOM` analysis rule, and a DP
  table is *unqueryable* until a privacy budget template exists. Results carry
  noise, so they are approximate, and querying spends a budget that eventually runs
  out. See [gotchas](doc/gotchas.md).
- **ID mapping** needs Entity Resolution assets in both accounts and a matching
  workflow the `TARGET` side must actually run. It is also the one thing here that
  cannot be applied in a single pass, which is why it is three roots rather than
  one. See [ID mapping](doc/id-mapping.md).
- **Lookalike modelling** demands **≥1,000,000 records over ≥100,000 users** — far
  more than a test fixture — takes hours to train, and is mostly CLI because AWS
  ships no resource types for it. See [Lookalike modelling](doc/lookalike.md).

In money, roughly: differential privacy **doubles** every query's compute bill, ID
mapping carries a **$100 one-time fee per collaboration** regardless of data volume,
and lookalike is billed per profile rather than per hour. Measured figures in
[What a query costs](doc/cost.md).

**One decision cannot be deferred: member abilities.** They are replacement-only in
the API, so adding one later destroys the collaboration *and every membership under
it*. That makes `CAN_RUN_JOB` a create-time choice if PySpark is even a
possibility, and the same for the ML abilities if *custom* modelling might follow.
Grant them up front — they cost nothing unused.

Lookalike modelling itself needs no ML ability, which is verified rather than
assumed: a member with `abilities = []` could still see a shared model. And
differential privacy and ID mapping are both configured per table and per
membership, so either can be added to a live collaboration without a rebuild.

## Layout

```
modules/                     13 single-purpose modules
examples/collaboration/      REQUIRED. Differential privacy is a setting in here
  creator/                   collaboration + membership + tables + analyses + DP
  member/                    membership + tables + privacy budget
  jobs/                      PySpark sources. Optional, but needs CAN_RUN_JOB
                             granted when the collaboration is CREATED
examples/id-mapping/         OPTIONAL. Only if the parties share no join key
  creator/                   one namespace per side, applied in parallel
  member/
  mapping/                   the workflow spanning both accounts, applied last
examples/lookalike/          OPTIONAL. Clean Rooms ML training data, plus the CLI
                             half AWS ships no resource types for
examples/client/             running a query: Python and Java, no console needed
doc/                         the topics below
```

**`examples/collaboration/` is the whole mandatory surface.** Everything else is a
feature you may not need, and each sits outside it for the same reason: it does not
share the collaboration's lifecycle. Destroying a collaboration should not destroy
an Entity Resolution namespace you have to re-populate, or a lookalike model that
took a day to train.

The variable lists make the boundary visible. `examples/lookalike/` has no
`collaboration_id` at all; `examples/id-mapping/{creator,member}` take only a
`membership_id`, and only because one resource of the several they create — the
namespace *association* — is collaboration-scoped.

## Start here

Terraform >= 1.9, one Region, and a credential path per account. Full list in
[Prerequisites](doc/prerequisites.md).

If you have two accounts and twenty minutes, prove the mechanic first:
**[QUICKSTART.md](examples/collaboration/QUICKSTART.md)** stands up a collaboration
and both memberships with no Glue tables, no data and no queries — `contribute_data
= false` on both sides, about two minutes of applying and a near-zero bill. It is
the cheapest way to find out that your credentials, Region and account IDs are
right before any of your data is involved.

The full path is two applies:

```bash
# 1. Creator — creates the collaboration and invites the member account
cd examples/collaboration/creator
cp terraform.tfvars.example terraform.tfvars    # edit section 1
terraform init && terraform apply
terraform output -raw member_tfvars             # hand this to the member

# 2. Member — creating the membership IS accepting; there is no accept API
cd ../member
cp terraform.tfvars.example terraform.tfvars    # paste member_tfvars in
terraform init && terraform apply
```

Each side edits one annotated `terraform.tfvars` and nothing else. Everything
beyond the required first section — a second table, PySpark, differential privacy,
ID mapping, lookalike ML — is a matter of uncommenting an example in that file.
Nothing is hardcoded.

Then run a query. Terraform stops at the collaboration: a query is an operation,
not a resource, so `StartProtectedQuery` has no Terraform representation and there
is nothing to `apply`. With no console access, use
[`examples/client/`](examples/client/) — the same six operations in Python and
Java, one file each.

```bash
python3 examples/client/python/cleanrooms_client.py discover
python3 examples/client/python/cleanrooms_client.py sql "SELECT ..."
```

## Documentation

| | |
|---|---|
| [Quickstart](examples/collaboration/QUICKSTART.md) | invite and join, in two minutes, with no data. **Start here** |
| [Prerequisites](doc/prerequisites.md) | tooling, accounts, and what your data must look like first |
| [Modules](doc/modules.md) | what each of the 13 modules does, and how providers are passed |
| [Running the example](doc/running.md) | the applies in order, with the values handed between them |
| [Split accounts](examples/collaboration/README.md) | joining a collaboration you did not create, and what trips up the member's apply |
| [Testing](doc/testing.md) | plan-time tests against mocked providers; no credentials needed |
| [What a query costs](doc/cost.md) | CRPU-hours, the two minimum charges, and measured examples |
| [Things that will bite you](doc/gotchas.md) | the service behaviours that cost a failed apply. **Read before changing `modules/`** |
| [Tearing down](doc/teardown.md) | the verified order, and the parts Terraform does not track |
| [ID mapping](doc/id-mapping.md) | why it is its own root, and the SOURCE/TARGET asymmetry |
| [Lookalike modelling](doc/lookalike.md) | who owns the model, who runs each step, and what bites |
| [What Terraform cannot do](doc/limits.md) | the runtime APIs, and the CLI commands the roots emit for them |
| [Running a query](examples/client/README.md) | Python and Java clients, and the query-time traps |

Two of those are worth reading before you write anything:
[Things that will bite you](doc/gotchas.md) for the collaboration itself, and
[Lookalike modelling](doc/lookalike.md) if ML is in scope — its abilities must be
granted when the collaboration is *first created*, because they are
replacement-only.

## License

Apache-2.0. See [LICENSE](LICENSE).
