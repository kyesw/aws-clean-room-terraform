# Modules

| Module | Purpose |
| --- | --- |
| `collaboration` | The collaboration: member list and abilities, per-member payer candidates, C3R encryption metadata, log and metric settings, allowed result Regions |
| `membership` | A member joining, plus default SQL and PySpark result destinations and the IAM role Clean Rooms uses to write them |
| `glue-data-source` | Supporting data plane: encrypted S3 bucket, Glue database and tables, optional Lake Formation registration. **No worked example** — see below |
| `data-upload` | Puts local files or inline content into S3 under a prefix — the PySpark job sources in the examples, and any small file you need in place before an apply |
| `table-access-role` | The role Clean Rooms assumes to read a member's data, with a confused-deputy-safe trust policy |
| `configured-table` | A table exposed to collaborations, with an aggregation, list, or custom analysis rule |
| `configured-table-association` | Per-collaboration controls layered on top: allowed result receivers and allowed additional analyses |
| `analysis-template` | An approved SQL query or PySpark job, with typed parameters |
| `privacy-budget-template` | Differential privacy policy (epsilon, noise per query, refresh) or access budget |
| `id-namespace-association` | Entity Resolution schema mapping, ID namespace, the canonicalising matching workflow a TARGET needs, and the Clean Rooms association |
| `id-mapping-workflow` | Entity Resolution ID mapping workflow over a SOURCE and TARGET namespace pair, and the role its job runs as |
| `id-mapping-table` | Clean Rooms ID mapping table over that workflow |
| `ml-training-dataset` | Population registered for Clean Rooms ML lookalike modelling, and the role that reads it |

Twelve of the thirteen are called from `examples/`, so you can copy a working
invocation. **`glue-data-source` is the exception**: it builds the data plane the
examples *assume already exists* — bucket, Glue database, Glue tables — so nothing
under `examples/` calls it. Reach for it only if your catalog entries do not exist
yet; its `variables.tf` is the reference, and note the `csv_typed` format, which
exists because `OpenCSVSerde` reports every column as a string and Clean Rooms ML
believes it (see [lookalike](lookalike.md)).

One thing to expect in your account: `id-namespace-association` creates a
single-resource `aws_cloudformation_stack`, because `AWS::CleanRooms::IdNamespaceAssociation`
is the one Clean Rooms resource type `awscc` does not cover. It is the only
CloudFormation in the project.

Modules take their provider from the caller, so the same module serves any
account:

```hcl
module "collaboration" {
  source = "../../modules/collaboration"

  providers = {
    awscc = awscc.creator
  }
  # ...
}
```
