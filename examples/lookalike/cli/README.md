# Lookalike modelling — the operational half

Terraform registers the training dataset. **Everything else here is CLI, and not by
choice**: `AWS::CleanRoomsML` has exactly three CloudFormation resource types —
`TrainingDataset`, `ConfiguredModelAlgorithm`, `ConfiguredModelAlgorithmAssociation`
— so `AudienceModel`, `ConfiguredAudienceModel`, the collaboration association and
audience generation have no declarative representation at all. Not in `awscc`, not
in `hashicorp/aws`, and not via the `aws_cloudformation_stack` escape hatch used
elsewhere in this repo, because that trick needs a CloudFormation type to exist.

Curiously, the equivalent step for *custom* models (`ConfiguredModelAlgorithmAssociation`)
does have a type. That looks like a coverage gap rather than a boundary, so it is
worth re-checking `AWS::CleanRoomsML` before building permanent tooling around
these scripts.

## Running them

The model owner's scripts derive their inputs from `terraform output` in the parent
root, so none of them contains an account ID, ARN, bucket or profile, and they work
unedited in any environment. No `jq` required.

```bash
cd ..            && terraform apply     # registers the training dataset
cd cli

./0-output-role.sh                      # role Clean Rooms ML writes segments with
./1-train.sh                            # HOURS. ^C is safe; ./status.sh resumes watching
./2-configure.sh  <audienceModelArn>    # disclosure settings. Still private
./3-associate.sh  <configuredModelArn>  # first step the partner can see

# the SEED party, in THEIR account — see "The seed party's two steps" below:
SEED_PROFILE=partner REGION=<region> \
SEED_URI=s3://their-bucket/lookalike-seed/seed_users.jsonl \
SEED_KMS_KEY_ARN=<key protecting it, omit for SSE-S3> \
  ./0b-seed-role.sh                     # prints the SEED_ROLE_ARN for the next step

PROFILE=<their-profile> REGION=<region> \
SEED_PROFILE=partner \
SEED_URI=s3://their-bucket/lookalike-seed/seed_users.jsonl \
SEED_ROLE_ARN=arn:aws:iam::<their-account>:role/<prefix>-lookalike-seed \
  ./4-generate.sh <configuredModelArn> <collaborationId>

# still the SEED party — see "Who exports" below. Not the model owner.
PROFILE=<their-profile> REGION=<region> \
  ./5-export.sh <audienceGenerationJobArn> 1000
```

`5-export.sh`'s size must be one of the bins `2-configure.sh` set. The default pair
agrees (`ABSOLUTE`, `1000/5000/10000`), but if you configured percentages you must
say so on both sides: `AUDIENCE_SIZE_TYPE=PERCENTAGE ./5-export.sh <jobArn> 10`.

## The seed party's two steps

They are a different organisation, so they hold neither this repo's Terraform state
nor the model owner's credentials. Two consequences:

**`0b-seed-role.sh` is standalone.** It sources no shared helpers and reads no
Terraform output — everything arrives as environment variables. It creates the role
Clean Rooms ML assumes to read the seed, which `4-generate.sh` requires and nothing
else in this repo creates.

**`4-generate.sh` needs `PROFILE` and `REGION` set explicitly.** It shares
`_common.sh` with the owner's scripts, and that derives `PROFILE`/`REGION` from
`terraform output` in `..`. Setting both skips the lookup — bash never evaluates a
`${VAR:-default}` when `VAR` is already set. Omit them outside the owner's
environment and it fails with `no 'aws_profile' output`, which reads like a broken
script rather than a missing variable.

The seed role's trust policy has two details that deny legitimate calls if guessed,
so `0b-seed-role.sh` follows [the documented shape][ml-roles] rather than inference:
`aws:SourceAccount` is the **seed party's own** account, not the model owner's, and
`aws:SourceArn` is an **`audience-generation-job/*`** ARN in that same account — not
the `configured-audience-model` ARN the call names. Confirmed in practice: the job
ARN a cross-account generation returns is in the seed party's account.

[ml-roles]: https://docs.aws.amazon.com/clean-rooms/latest/userguide/ml-roles.html

`./status.sh` at any point shows what exists, what Terraform owns and what the
partner can see. `./retrain.sh` trains a replacement and swaps it in without
touching the association.

Override anything via the environment: `PROFILE`, `REGION`, `NAME_PREFIX`, `STAMP`,
`SHARED_METRICS`, `MIN_SEED_SIZE`, `AUDIENCE_SIZE_BINS`.

## What each step actually decides

| Step | Visible to partner? | Decision it locks in |
|---|---|---|
| `0-output-role` | no | which bucket/prefix segments may be written to |
| `0b-seed-role` | n/a | which seed file the service may read — *the partner's own account* |
| `1-train` | no | which population the model knows — hours of compute |
| `2-configure` | no | **disclosure**: shared metrics, seed floor, exportable sizes |
| `3-associate` | **yes** | that the partner may invoke the model at all |
| `4-generate` | — | which users to look for (partner's choice) |
| `5-export` | no | how many users leave, to the model owner's bucket — **run by the partner** |

## Who exports

The partner, not you — which is counter-intuitive enough to be worth its own
section, because the obvious reading is that the party receiving the segment asks
for it.

`StartAudienceExportJob` is authorised against the **audience generation job**, and
that job is a resource in the *seed party's* account. Run it as the model owner and
you get:

```
AccessDeniedException: User: ... is not authorized to perform:
cleanrooms-ml:StartAudienceExportJob on resource:
arn:...:<partner-account>:audience-generation-job/...
because no resource-based policy allows the ... action
```

`--manage-resource-policies` on the association does not change this.

It costs nothing in privacy terms, because export takes no destination: the location
is fixed on the configured model. So the partner triggers delivery, cannot redirect
it, and cannot read the result — verified live, the exporting account gets
`AccessDenied` listing the very prefix it just caused to be written. In practice
agree who runs step 5 up front, since the party who wants the segment cannot
fetch it themselves.

Steps 0–2 are entirely private. You can train a model, inspect it, and only then
decide whether to share it — or never share it and use it single-account.

## Things worth knowing before you start

**Pre-flight the Lake Formation check.** `1-train.sh` does this for you because it
cost two failed training runs to find. Clean Rooms ML reads the `default` Glue
database during training, and if Lake Formation manages it the run fails ~5 minutes
in with `Unable to access glue resources ... the required Glue table` — pointing at
entirely the wrong resource. The fix needs a Lake Formation *data lake admin*, not
an ordinary account admin.

**Nothing leaves the model owner's account.** Not the training data, not the model,
not the segment. `start-audience-export-job` takes no destination — the location is
fixed on the configured model — so the seed provider can never redirect results to
itself. It receives the right to invoke the model, and with
`SHARED_METRICS=NONE` not even relevance metrics.

**Seed IDs must share the training data's identifier space.** Matching is on literal
`USER_ID` values. Unrelated ID spaces produce an empty segment rather than an error,
so both parties need an agreed identifier — a hashed email, a shared ad ID.

**Models are immutable and names are unique.** Retraining creates a new model; a
`CREATE_FAILED` one keeps its name until deleted, and deletes linger in
`DELETE_PENDING` for a minute or two. Hence the date-stamped names, and why
`retrain.sh` does not delete the old model automatically.

**Terraform does not track the association.** No drift detection, and
`terraform destroy` will not remove it.

## Tearing this down

Order matters, and two of these are invisible to Terraform:

```bash
# 1. The association, FIRST — it hangs off the creator's membership, so it must go
#    before the collaboration is torn down or it dangles.
aws cleanrooms delete-configured-audience-model-association \
  --membership-identifier <membership id> \
  --configured-audience-model-association-identifier <id>

# 2. Configured model first: it holds a reference to the audience model.
aws cleanroomsml delete-configured-audience-model --configured-audience-model-arn <arn>
aws cleanroomsml delete-audience-model --audience-model-arn <arn>

# 3. The writer role from 0-output-role.sh.
aws iam delete-role-policy --role-name <prefix>-lookalike-output --policy-name write-segments
aws iam delete-role --role-name <prefix>-lookalike-output

# 3b. The seed party's reader role, in THEIR account — their cleanup, not yours.
aws iam delete-role-policy --profile <theirs> \
  --role-name <prefix>-lookalike-seed --policy-name read-seed
aws iam delete-role --profile <theirs> --role-name <prefix>-lookalike-seed

# 4. Finally the declarative part.
cd .. && terraform destroy
```

Deletes are not instant: an audience model sits in `DELETE_PENDING` for a minute or
two and holds its name while it does, so a same-name recreate will fail with
`ConflictException` until it clears.

None of this is needed to tear down the *collaboration* — lookalike is a separate
lifecycle and survives it. See [Tearing down](../../../doc/teardown.md).
