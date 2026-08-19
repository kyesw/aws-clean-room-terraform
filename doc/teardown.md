# Tearing down

`terraform destroy` alone is not enough, and the order matters. This sequence is
verified — every step below has been run against a live collaboration.

**First, anything Terraform does not track.** These have no resource type, so no
state records them and no destroy removes them. Miss them and they dangle against
resources that no longer exist:

```bash
# A shared lookalike model. Hangs off the CREATOR's membership, so it must go
# before that membership is destroyed.
aws cleanrooms list-configured-audience-model-associations \
  --membership-identifier <creator membership id>
aws cleanrooms delete-configured-audience-model-association \
  --membership-identifier <creator membership id> \
  --configured-audience-model-association-identifier <id>
```

**Then the roots, in this order:**

```bash
# 1. The cross-account mapping workflow first. It holds a reference to the OTHER
#    account's ID namespace, which otherwise blocks that namespace from deleting.
terraform -chdir=examples/id-mapping/mapping destroy

# 2. Then each side's namespace. These are only here because their ASSOCIATION
#    hangs off a membership; skip if you intend to keep the collaboration.
terraform -chdir=examples/id-mapping/member destroy
terraform -chdir=examples/id-mapping/creator destroy

# 3. The member's collaboration root, in full.
terraform -chdir=examples/collaboration/member destroy

# 4. Delete the COLLABORATION before touching the creator. Skipping this is the
#    single most common teardown failure — see below.
aws cleanrooms delete-collaboration --collaboration-identifier <id>

# 5. Now the creator.
terraform -chdir=examples/collaboration/creator destroy
```

Step 4 is not optional. Terraform's graph destroys the membership before the
collaboration, and Clean Rooms refuses that:

```
Cannot delete membership for the creator of the collaboration
while their membership is still ACTIVE.
```

Recovery is simply to run step 4 and re-run the destroy — the membership flips to
`COLLABORATION_DELETED` and deletes cleanly. Nothing is left broken, so hitting
this costs a minute rather than a rebuild.

**Lookalike modelling is separate**, deliberately, and survives all of the above.
Retire it only when you actually mean to — a trained model costs hours:

```bash
terraform -chdir=examples/lookalike destroy      # the training dataset + its role

# then the CLI-managed half. Configured model first: it holds a reference to the
# audience model, not the other way round.
aws cleanroomsml delete-configured-audience-model --configured-audience-model-arn <arn>
aws cleanroomsml delete-audience-model --audience-model-arn <arn>
aws iam delete-role-policy --role-name <prefix>-lookalike-output --policy-name write-segments
aws iam delete-role --role-name <prefix>-lookalike-output

# The seed party's reader role lives in THEIR account, so it is their cleanup and
# no credential you hold can remove it. Easy to forget precisely because it is the
# one lookalike resource outside the model owner's account.
aws iam delete-role-policy --profile <theirs> \
  --role-name <prefix>-lookalike-seed --policy-name read-seed
aws iam delete-role --profile <theirs> --role-name <prefix>-lookalike-seed
```

**The data plane goes last, if ever.** Buckets, Glue catalogs and KMS keys outlive
collaborations by design — that is why they are separate roots. Destroying them
means re-uploading data and minting new keys, which changes every bucket name and
key ARN in every `terraform.tfvars`.
