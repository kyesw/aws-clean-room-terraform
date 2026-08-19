# Lookalike modelling is its own root, for a different reason

`id-mapping/` is separate because it needs an input from the *other* account's
apply. `examples/lookalike/` is separate because of **lifecycle**, the same reason
your buckets and Glue catalog are not in here either: things that outlive a
collaboration must not be destroyed with it.

Everything about a lookalike model is single-account, so it could technically sit
in the creator root — and did, briefly, which is how the hazard became obvious. A
`terraform destroy` of the collaboration would take the training dataset with it,
and with it the ability to retrain, while the trained model — which Terraform does
not manage at all — survived. One trained model can also be configured several ways
and associated to several collaborations, so tying it to any one of them is simply
the wrong shape.

The giveaway is the variable list: `examples/lookalike/` has no `collaboration_id`,
and `membership_id` is optional and read by **no resource** — it exists only to
fill in one CLI command.

The flow, and how much of it is Terraform:

**A lookalike model trains only on its owner's data.** There is no cross-account
training, and this is the fact to internalise before choosing sides:
`CreateAudienceModel` takes a `trainingDatasetArn`, and a training dataset points
at a Glue table in its *own* account. So whoever registers the population owns the
model, owns the output, and keeps every byte of that data in their account. The
other party contributes a seed list of user IDs and nothing else — and their data
does not influence the model at all.

That single constraint decides who owns what:

| Step | Who | Terraform? |
|---|---|---|
| Register the population as a `TrainingDataset` | the model owner | **yes** — `examples/lookalike/` |
| `CreateAudienceModel` — AWS trains its own model on it | same account | no CFN resource type |
| `CreateConfiguredAudienceModel` — output destination, shared metrics, min seed size | same account | no CFN resource type |
| `CreateConfiguredAudienceModelAssociation` — expose to the collaboration | same account, own membership | no CFN resource type |
| A role that can read the seed file | the *other* side, in their account | no — `0b-seed-role.sh` |
| `StartAudienceGenerationJob` — with a small seed sample | the *other* side | runtime operation |
| `StartAudienceExportJob` — deliver the segment | the *other* side too, see below | runtime operation |

Steps 1–3 are private: the partner sees nothing until the association, so a model
can be trained and inspected before any decision to share it. And the association
hangs off the owner's **own** membership — unlike an ID mapping table, which belongs
to the *querying* membership, and that mismatch is what drags ID mapping into a
cross-account root.

**In this example the creator owns the model.** It registers `ml_interactions`
(1,021,950 rows over 120,000 users) and the member supplies
`lookalike-seed/seed_users.jsonl` — 1,000 IDs. The segment therefore comes from the
creator's population, chosen so that no creator data ever leaves the creator
account; the cost is that the member's data does not contribute to the model. For a
segment drawn from the member's population instead, the *member* registers the
training data and the model lives there — point `examples/lookalike/` at the member
profile and table.

**Who ends up with what.** The segment always lands in the *model owner's* bucket:
`start-audience-export-job` takes no destination, so the output location on the
configured model is the only one there is. That makes the model owner the party who
acts on the result, and it means nothing at all leaves their account — not the raw
data, not the trained model, not the segment. The partner receives the right to
*invoke* the model, never a copy of it, and with
`shared-audience-metrics NONE` not even relevance metrics. The single flow is
inbound: the partner's seed IDs.

**But the partner runs the export, not the model owner.** `StartAudienceExportJob`
is authorised against the *audience generation job*, which is a resource in the seed
party's account, so the owner attempting it gets `AccessDeniedException ... because
no resource-based policy allows the cleanrooms-ml:StartAudienceExportJob action` —
and `--manage-resource-policies` on the association does not help. Since export
takes no destination, this costs nothing in privacy terms: the partner triggers
delivery, cannot redirect it, and cannot read the result. Verified end to end — the
exporting account gets `AccessDenied` listing the prefix it just caused to be
written. The practical consequence is that the two sides must agree who runs the
final step, because the party that wants the segment cannot fetch it itself.

Note the consequence for role naming in this example. The model owner effectively
plays the *publisher's* part — large audience, receives and activates the segment —
while the seed provider plays the *advertiser's*. Here the creator owns the model,
so the creator is in the publisher's seat even though its example tables are
advertiser-shaped (`advertiser_id`, `campaigns`). That is deliberate: keeping every
byte of creator data inside the creator account was the requirement, and it
outranks matching the textbook role names. If instead you want the segment drawn
from the *partner's* population — the classic advertiser-seeds-publisher case —
then the partner must own the model, and `examples/lookalike/` is applied with
their profile and their table.

The seed is JSON lines in S3, not a Glue table, because
`StartAudienceGenerationJob` takes a seed either from a SQL query inside the
collaboration or straight from S3 as `{"user_id": "..."}` lines. Seed size must be
25–500,000 unique IDs and at least the `minMatchingSeedSize` on the configured model
(default 500 — which the creator's 150-row `customers` table could never have
satisfied, hence a purpose-made seed file).

**Retraining never disturbs the partner.** There is no `update-audience-model` — a
trained model is immutable — but `update-configured-audience-model` accepts
`--audience-model-arn`. So you train a new model and repoint the existing configured
model at it: the configured model's ARN is unchanged, the association is untouched,
and the partner silently gets the new model. The training dataset does not change
either, since it names a Glue *table*; fresh data in the same prefix is picked up
with no Terraform change at all. `examples/lookalike/cli/retrain.sh` does the
sequence; `terraform output next_steps` lists it alongside the rest of the CLI half.

## What actually bites, learned by running it

Every one of these cost a failed attempt.

**The training data minimums are large, and enforced.** At least **1,000,000
records** over at least **100,000 unique user IDs** with **2+ interactions each**.
A normal-sized test table is nowhere near: the 431-row, 181-user table these
examples were exercised against is ~2,300x short. That is why `ml_interactions` is
a separate table with its own S3 prefix rather than a scaled-up `transactions` —
scaling the analytics table would have destroyed the small deliberate overlap and
the `minimum = 2` aggregation threshold the rest of the example teaches. Expect to
point `examples/lookalike/` at a table built for it, not at your analytics table.

**`TIMESTAMP` must be Unix epoch seconds, typed.** `bigint`, `int` or `timestamp`
— not a date string. A `2026-05-10` column cannot be used, which is why the ML
table carries `event_ts` rather than reusing `order_date`.

**`OpenCSVSerde` makes every column a string, and Clean Rooms ML believes it.**
This is the subtle one. Declaring `event_ts` as `bigint` in Glue is not enough:
Clean Rooms ML resolves types *through the SerDe*, and `OpenCSVSerde` reports
everything as `string`, so `CreateAudienceModel` fails minutes in with

```
InvalidSchema: Invalid datatype for TIMESTAMP columns in INTERACTIONS dataset.
The columns 'event_ts' (string) must be long, timestamp, or integer.
```

even though `aws glue get-table` shows `bigint`. `modules/glue-data-source` gained
a `csv_typed` format for this: same CSV files, `LazySimpleSerDe`, which honours
declared types. The trade-off is no quoted-field handling, so use `csv` for
anything with free text and `csv_typed` for ML training tables.

**The service reorders the schema list, and `training_data` forces replacement.**
Sent `[user_id, item_id, event_ts, ...]`, read back
`[item_id, event_ts, user_id, ...]`. Left unmanaged, every routine plan wants to
destroy and recreate the training dataset — taking any audience model trained from
it with it. `modules/ml-training-dataset` therefore sets
`ignore_changes = [training_data]`, the same defence `modules/collaboration` uses
for `members`. The ordering is not documented and is not alphabetical, so writing
the config to match it is not an option.

**`catalog_id` reads back populated.** Omit it and the API returns the account ID,
which is a permanent diff on a replacement-forcing attribute. The module defaults
it to the current account. Same failure shape as `payment_configuration`.

**IAM propagation applies here too.** `CreateTrainingDataset` validates the role
immediately. Observed: role created in ~2s, dataset creation failed, an identical
re-apply seconds later succeeded. The module now waits, like
`modules/table-access-role` does.

**The seed provider needs no ML abilities to see a shared model.** Verified against
a live collaboration: the member had `abilities = []` and no `member_ml` whatsoever,
and `list-collaboration-configured-audience-model-associations` still returned the
association. So `CAN_RECEIVE_MODEL_OUTPUT` / `CAN_RECEIVE_INFERENCE_OUTPUT` govern
custom modelling, not lookalike discovery.

Grant them anyway if lookalike *might* later be joined by custom modelling, because
abilities are replacement-only and adding one later destroys the collaboration and
every membership under it. Costless when unused.

**The seed party needs a role of its own, and its trust policy is counter-intuitive.**
`StartAudienceGenerationJob` takes a `roleArn` that must be able to read the seed
file — a role in the *seed party's* account, which the model owner cannot create.
Both conditions on it point at the seed party, not the model owner:

- `aws:SourceAccount` is the **seed party's own** account. The seed party makes the
  call, so the service acts on its behalf even though the model belongs elsewhere.
- `aws:SourceArn` is an **`audience-generation-job/*`** ARN in that same account —
  *not* the `configured-audience-model` ARN the call names, which is the natural
  guess and would deny every call. Confirmed live: a cross-account generation
  returns a job ARN in the seed party's account.

Both use the `*IfExists` forms, because the service does not always populate them
and the hard forms then deny. `examples/lookalike/cli/0b-seed-role.sh` builds it;
it is standalone rather than sharing `_common.sh`, because a real seed party has
neither the model owner's Terraform state nor their credentials.

**Training reads the `default` Glue database, and Lake Formation can block it.**
The worst error of the lot, because the message points somewhere else entirely:

```
AccessDenied: Unable to access glue resources.  Please ensure the role provided
has sufficient permissions to read the required Glue table.
```

It is not the required Glue table. CloudTrail shows the denied call is
`glue:GetDatabase` on **`default`** — a database you never configured and that
holds none of your data. Clean Rooms ML touches it during training, presumably
Spark metastore initialisation, which is why `modules/ml-training-dataset` grants
`glue:GetDatabase` on `database/default` alongside the real database.

An IAM grant is not enough. If `default` is Lake Formation–managed *and* has had
`IAM_ALLOWED_PRINCIPALS` removed — which happens as soon as anyone makes an
explicit LF grant on it, and is common in accounts that also run SageMaker,
DataZone or EMR — Lake Formation denies the call regardless of the role policy.
Confirm with:

```bash
aws glue get-database --name default
#   AccessDeniedException: Insufficient Lake Formation permission(s):
#   Required Describe on default

aws lakeformation list-permissions --resource '{"Database":{"Name":"default"}}'
#   healthy accounts show IAM_ALLOWED_PRINCIPALS with ALL
```

The fix is one Lake Formation grant, but it must come from a **data lake admin** —
an ordinary admin IAM user cannot make it, and cannot even read `default` to
diagnose it:

```bash
aws lakeformation grant-permissions   --principal DataLakePrincipalIdentifier=<training role ARN>   --resource '{"Database":{"Name":"default"}}'   --permissions DESCRIBE
```

Check this before you spend an hour training. It is silent until the job fails.

**The CLI service name is `cleanroomsml`, not `cleanrooms-ml`.** The ARNs use
`cleanrooms-ml`, so the mismatch is easy to carry into a command, and the CLI
rejects it with `Found invalid choice`.

**Training takes hours.** AWS documents up to 24 for the deep neural network, and
it is not retrained automatically — weekly retraining is the recommendation. Nor
is a `CREATE_FAILED` model reusable: delete it before recreating under the same
name, and the delete itself takes a minute or two during which the name stays
taken.

**Custom modelling is deliberately not here.** Bringing your own container is
supported by the service — `ConfiguredModelAlgorithm` and its association both
have CloudFormation resource types — but the part that matters is the privacy
configuration: what may be logged and to whom, how much noise goes on training
metrics, which artifacts may leave the clean room and how large they may be. Those
depend on your model, your threat model and your partner, so a generic sample
would be actively misleading. Treat it as a design conversation; the building
blocks are the two resource types above.

Note also that custom modelling does **not** consume a `TrainingDataset` — it
takes its input from an `MLInputChannel` built from a Spark SQL query. The
`TrainingDataset` resource belongs solely to the lookalike path.
