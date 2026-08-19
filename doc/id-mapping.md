# ID mapping spans accounts, so it is its own root

Every root here is single-pass. The one thing that cannot be is ID mapping,
because the Entity Resolution mapping workflow takes an ID namespace ARN from each
account, and neither Terraform nor Clean Rooms derives the other party's for you —
the two namespace associations are prerequisites, not triggers.

Rather than making the whole creator root two-pass, that work is a third root:

```bash
# Each side registers its own namespace. Independent — run them in parallel.
cd examples/id-mapping/creator
terraform apply                        # SOURCE namespace + association
terraform output -raw mapping_tfvars

cd ../member
terraform apply                        # TARGET namespace + matching workflow + association
terraform output -raw id_namespace_arn # the one value that must be handed over

# Then, by whichever side can query:
cd ../mapping
terraform apply                        # workflow over the pair + mapping table
terraform output -raw populate_command # creating the workflow does not run it
```

Two asymmetries to plan around. A `TARGET` namespace needs a canonicalising Entity
Resolution *matching* workflow before it can be mapped onto, so that side is the
heavier one to apply; `SOURCE` points straight at its Glue table. And the mapping
table belongs to the querying membership, so `id-mapping/` is applied with the
credentials of the member who can query, referencing the other namespace by ARN
only.

Tear down in reverse: `id-mapping/` first, because the mapping workflow holds a
cross-account reference to the member's namespace and destroying the member while it
exists can leave that namespace undeletable. Full order in
[Tearing down](teardown.md).
