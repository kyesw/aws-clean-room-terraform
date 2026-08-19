# Running an analysis — Python and Java

Terraform builds the collaboration. It cannot run a query: `StartProtectedQuery`,
`GetProtectedQuery` and the rest have no CloudFormation or Terraform
representation, by design — a query is an operation, not a resource. So if you have
no console access, this is how an analysis gets submitted.

Both files do the same six things and print the same output. Pick a language, copy
the file into your own project, and edit it. They are deliberately one file each,
with no framework and no abstraction to learn.

| | |
|---|---|
| [`python/cleanrooms_client.py`](python/cleanrooms_client.py) | one file, one dependency (`boto3`) |
| [`java/`](java/) | one class, two dependencies (`cleanrooms`, `s3`) |

```bash
export AWS_PROFILE=... AWS_REGION=...

# Python
pip install -r python/requirements.txt
python3 python/cleanrooms_client.py discover
python3 python/cleanrooms_client.py sql "SELECT c.segment AS segment, COUNT(DISTINCT t.user_id) AS users FROM transactions t INNER JOIN customers c ON t.user_id = c.user_id GROUP BY c.segment"

# Java — identical output
cd java
mvn -q exec:java -Dexec.args="discover"
mvn -q exec:java -Dexec.args="sql SELECT c.segment AS segment, COUNT(DISTINCT t.user_id) AS users FROM transactions t INNER JOIN customers c ON t.user_id = c.user_id GROUP BY c.segment"
```

Commands: `discover`, `sql <query>`, `template <arn> [k=v ...]`, `results <queryId>`,
`history`, `cancel <queryId>`.

Credentials come from the normal SDK chain, so the creator and the member run the
identical file against their own accounts. Everything is read-only except `sql`,
`template` (which spend query compute) and `cancel`.

Start with `discover`. It prints your membership, your abilities, where results
land, the table names your SQL may reference, and the analysis templates available
— which is everything you need before writing a query, and nothing you can guess.

## What the service makes you know

Each of these is a real failure someone hits once.

**A membership, not a collaboration, is the handle.** Every query-time API is
scoped to a membership. A collaboration you have been invited to but not joined has
no membership and nothing to query against, and there is no accept-invitation API —
creating the membership *is* accepting. With exactly one active membership both
files find it themselves; with several they refuse to guess and ask for
`CR_MEMBERSHIP_ID`.

**SQL names the configured table association, not the Glue table.** The name a
query author writes is the one chosen when the table was brought into the
collaboration, which is usually neither the Glue table name nor the configured
table name. `discover` prints the correct names; so does
`terraform output associated_table_names`.

**Analysis templates only work on `CUSTOM`-rule tables.** A template that
references an `AGGREGATION` or `LIST` table is rejected outright:

```
The table(s): [customers, transactions] referenced in the analysis template: ...
have an analysis rule type other than "Custom". Analysis templates can only
reference tables with the "Custom" analysis rule.
```

So `AGGREGATION` and `LIST` tables are queried with **ad hoc SQL**, and templates
are for the `CUSTOM` rule — including differential privacy tables, where a template
is the normal way to publish an approved analysis. `discover` labels each table with
its rule so you can tell which path applies.

**There are two different refusals, and only one is free.** A `ValidationException`
from `StartProtectedQuery` is synchronous: nothing ran, nothing was billed. A query
that is *accepted* and later reaches `FAILED` was refused by the analysis rule or
the SQL engine after compute was billed — for example `Aggregate on star is not
supported when querying tables with differential privacy turned on`, for a
`COUNT(*)` against a DP table. Both files distinguish them.

**Always alias your columns.** A column with no alias comes back named
`column__0`, `column__1`. `SELECT c.segment` gives you `column__0`;
`SELECT c.segment AS segment` gives you `segment`.

**There are no waiters.** The service model ships none, so both files poll.
`SUBMITTED` is queued, `STARTED` is compute running. `TIMED_OUT` is the service
giving up, which is not the same as your loop giving up while the query continues
server-side.

**Results arrive through S3, not the API.** `result.output.s3.location` is a
**prefix**, not a file — even with `singleFileOutput = true` — and it contains a
zero-byte `_SUCCESS` marker next to the data, so filter before reading. The format
is whatever the membership default says (`CSV` here, `PARQUET` is the alternative
and needs a parser neither sample includes). Overriding the destination per query
changes the bucket but **not** the role Clean Rooms writes with — there is no
`roleArn` on a per-query result configuration — so naming a bucket that role cannot
write to runs the query, bills the compute, and fails at the very end. And when
results are delivered to another member, the output carries a `memberList` of
account IDs and no location: the querying account genuinely cannot read them.

## Who may run what

Abilities are per *account*, granted by the creator at invitation time, and
replacement-only — a member cannot change them at runtime. In this repo's example
the member is a data contributor with no abilities, so only the creator can submit.
`discover` prints yours.

IAM is the second, independent gate, and the one that narrows *which principals
inside* your account may submit. Grant a dedicated role the runtime actions and
give nobody else `cleanrooms:StartProtectedQuery`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "RunAndTrackAnalyses",
      "Effect": "Allow",
      "Action": [
        "cleanrooms:StartProtectedQuery",
        "cleanrooms:GetProtectedQuery",
        "cleanrooms:ListProtectedQueries",
        "cleanrooms:UpdateProtectedQuery"
      ],
      "Resource": "arn:aws:cleanrooms:<region>:<your-account>:membership/<membership-id>"
    },
    {
      "Sid": "DiscoverWhatCanBeRun",
      "Effect": "Allow",
      "Action": [
        "cleanrooms:ListCollaborations",
        "cleanrooms:GetCollaboration",
        "cleanrooms:ListMemberships",
        "cleanrooms:GetMembership",
        "cleanrooms:ListSchemas",
        "cleanrooms:BatchGetSchema",
        "cleanrooms:ListCollaborationAnalysisTemplates",
        "cleanrooms:GetCollaborationAnalysisTemplate"
      ],
      "Resource": "*"
    },
    {
      "Sid": "ReadResults",
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:ListBucket"],
      "Resource": [
        "arn:aws:s3:::<results-bucket>",
        "arn:aws:s3:::<results-bucket>/<key-prefix>/*"
      ]
    }
  ]
}
```

The list and get actions are account-wide because they are not addressed at a single
resource. AWS's own sample policy scopes `GetProtectedQuery` and
`UpdateProtectedQuery` to the membership ARN but uses `"Resource": "*"` for
`StartProtectedQuery`, so verify resource-level scoping against your own
collaboration before relying on it, and widen that statement if a scoped policy
denies.

Reading the results is the stronger lock. Results land in your bucket, so a bucket
policy — and the KMS key policy, when the bucket uses a CMK — naming only this role
keeps every other principal in the account out of the output even if they could
somehow start a query.

Note what IAM cannot do: `cleanrooms:StartProtectedQuery` is one action covering
every analysis in the membership, so it cannot say "this role may run template A but
not template B". Narrowing *which* analysis may run is the job of the data
provider's analysis rule, not of IAM.

Nothing in this repo creates such a role. The IAM roles Terraform builds are the
service roles Clean Rooms assumes to read Glue and S3 and to write results — not the
human or pipeline identity that submits a query.
