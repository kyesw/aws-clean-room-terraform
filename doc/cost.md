# What a query costs

Clean Rooms bills compute in **CRPU-hours** (Clean Rooms Processing Unit). You pay
for how long a query runs times how much compute you asked for — not for rows
scanned, not for storage, and not for startup or shutdown time.

Two numbers do most of the damage, and neither is obvious:

- **A SQL query has a 60-second minimum charge.** Billing is per-second after that.
- **A PySpark job has a 10-minute minimum charge.** Ten minutes, for a job that
  finishes in three seconds.

So the floor on a trivial SQL query is about **$1.25**, and on a trivial PySpark job
about **$25** — with the default compute both are given. That 20x gap is the single
most important cost fact here.

## Rates

Per CRPU-hour. These vary by Region; below are the Region every measurement on this
page was taken in and the one AWS's own examples use, read from the Price List API
(effective 2026-07-01).

| | Seoul `ap-northeast-2` | N. Virginia `us-east-1` |
|---|---|---|
| Spark SQL | $2.34 | $2.00 |
| Spark SQL **with differential privacy** | $4.68 | $4.00 |
| PySpark | $4.68 | $4.00 |

Differential privacy is billed as a **second line item at the same rate as the
query**, so enabling it does not add a little — it **doubles** the bill.

Check your own Region before quoting any of this:

```bash
aws pricing get-products --service-code AWSCleanRooms --region us-east-1 \
  --filters Type=TERM_MATCH,Field=regionCode,Value=<your-region> \
  --query 'PriceList' --output text | grep -o 'CRPU[^}]*' | head
```

(You may also see a much cheaper `RunSQLAnalysis` rate. That is the withdrawn
`CLEAN_ROOMS_SQL` engine, not the `SPARK` engine every collaboration now uses.)

## How much compute you asked for

CRPUs come from instance type times worker count. **The default is 32 CRPUs** —
`CR.1X` with 16 workers — whether or not your data justifies it.

| Instance | CRPUs each | SQL workers | PySpark workers |
|---|---|---|---|
| `CR.1X` | 2 | 2–128 | 4–128 |
| `CR.4X` | 8 | 2–32 | 4–32 |
| `CR.8X` | 16 | 2–16 | — |

Set it per query. Neither sample client in [`examples/client/`](../examples/client/)
does, so both get the 32-CRPU default:

```bash
aws cleanrooms start-protected-query ... \
  --compute-configuration '{"worker":{"type":"CR.1X","number":2}}'
```

## Worked examples, measured not estimated

Every figure below is from a real run in Seoul, against a deliberately tiny test
dataset: 431 transactions joined to 151 customers. Small data is the point — it is
what shows that the default compute setting is the expensive mistake.

**The default, 32 CRPUs.** Ran in 9,823 ms, billed at the 60-second minimum:

```
60s / 3600 = 0.01667 h  ×  32 CRPU  =  0.533 CRPU-hours  ×  $2.34  =  $1.25
```

**The same query with 2 workers, 4 CRPUs.** Ran in **9,035 ms — slightly *faster***,
because 431 rows cannot use 16 workers:

```
0.01667 h  ×  4 CRPU  =  0.0667 CRPU-hours  ×  $2.34  =  $0.16
```

**Eight times cheaper, and no slower.** On small data the default is pure waste. The
lever only starts paying the other way once a query is genuinely parallel — cost
tracks *duration*, so more workers are worth it exactly when they cut the clock by
more than they add in CRPUs.

**With differential privacy**, the default query becomes `0.533 × $4.68` = **$2.50**.

**As a PySpark job instead**, the same trivial analysis at the default 32 CRPUs:

```
600s / 3600 = 0.1667 h  ×  32 CRPU  =  5.33 CRPU-hours  ×  $4.68  =  $24.96
```

Dropping to the PySpark minimum of 4 `CR.1X` workers still costs **$6.24**. Use
PySpark because you need Python, not because the analysis is small.

## ID mapping has a $100 floor

Entity Resolution is billed per 1,000 records, and does **not** vary by Region:

| | Price |
|---|---|
| Data preparation | $0.10 per 1,000 records |
| Rule-based matching | $0.50 per 1,000 records *matched* |
| **Base fee** | **$100.00 one-time, per collaboration** |

For a 150-record identity graph on each side, at an illustrative 60% match rate:

```
prep      150 records   →    $0.015
matching   90 matched   →    $0.045
base fee                →  $100.00
                           --------
                             $100.06
```

The data is free; the base fee is everything. Worth knowing before you enable ID
mapping for a proof of concept — and another reason to
[skip it when both parties already share a join key](../README.md#which-features-do-you-need).

## Lookalike modelling is per profile, not per hour

Also Region-independent. The **model owner** is billed for both training and every
segment generated:

| | Price |
|---|---|
| Training dataset | $0.04 per 1,000 profiles |
| Lookalike segment | $0.25 per 1,000 profiles |

The measured run behind [lookalike](lookalike.md) — 120,000 users trained, one
12,000-profile segment exported:

```
training   120,000 profiles  ×  $0.04 / 1,000  =  $4.80
segment     12,000 profiles  ×  $0.25 / 1,000  =  $3.00
                                                  -----
                                                  $7.80
```

Note that **retraining bills the full training dataset again**. At the recommended
weekly cadence, 120,000 profiles is $4.80 a week; the 50-million-profile figure in
AWS's own example is $2,000 *per training*. Segments are the expensive half at
scale — $0.25 per 1,000 means a 2-million-profile segment is $500 each time.

## What else lands on your bill

- **S3 and Glue, charged to the data contributor.** Every member contributing a
  table pays standard S3 API and retrieval fees plus Glue Data Catalog API fees when
  their data is used in a query — *even if they never run one themselves*.
- **Query results** sit in your own S3 bucket at normal S3 rates.
- **Intermediate tables**, if you create them, are billed per GB-month for as long
  as they exist ($0.025 in Seoul, $0.023 in `us-east-1`) and charged to whoever
  created them.
- **No free tier** for PySpark, Clean Rooms ML, or Entity Resolution.

## Who gets the bill

**No cost is ever split.** Each query is billed **wholly to one account**. The
collaboration's payment configuration is an *allowlist of payer candidates*, not an
allocation — the API is explicit that "one or more members can be configured as
payer candidates", and the console presents the payer list as a multi-select.

The account that actually pays is settled **per query**, and can be named at
submission:

```bash
aws cleanrooms start-protected-query ... \
  --query-compute-payer-account-id <account>     # --job-compute-... for PySpark
```

Whichever account it resolves to is recorded on the query as
`queryComputePayerAccountId`. Three rules decide it, and they compose:

1. **The candidate list says who *may* be billed**, and it is enforced. Naming an
   account that is not a candidate fails before any compute runs, so nothing is
   billed:

   ```
   ValidationException: The selected payer account <member-account-id> is not
   configured as a payer candidate for query compute.
   reason: INVALID_CONFIGURATION
   ```

2. **The default is the member who runs the query.** Omit
   `--query-compute-payer-account-id` and the submitter is billed, provided it is a
   candidate.

3. **The submitter may name any *other* candidate instead**, shifting that one
   query's cost onto them.

Which gives:

| Candidates | Who pays |
|---|---|
| **creator only** | the creator, whoever submits |
| **member only** | **the member, whoever submits.** It is the only legal payer, so the creator running its own analysis is still billed to the member — and the creator *cannot* pay even if it wants to |
| **both** | **by default whoever submits**: creator's queries → creator, member's queries → member. But either may explicitly name the other |

So two candidates behaves "fairly" by default — each side funds its own analyses —
while still allowing a deliberate exception, such as the data provider agreeing to
fund one particular study. What it does *not* give you is enforcement: nothing stops
a submitter naming the other candidate, so if that matters, put it in the
collaboration agreement rather than relying on the service.

Configure nobody at all and the default is the same: the member who can query pays.

In this repo it is the `payment` variable — `payment_configuration` in
`modules/collaboration`, mirrored by the member's `payment`. Both sides must agree
exactly: the API rejects both claiming a cost you were not assigned and declining
one you were, which is why the member's `payment = {}` is correct when the creator
kept everything.

Changing it later replaces the collaboration and every membership under it, because
`members` is replacement-only in the resource — so decide it up front alongside
`CAN_RUN_JOB`. The *service* is less strict:
`CreateCollaborationChangeRequest` can reassign payers on a live collaboration, but
that is out of band from Terraform and shows up as drift. See
[gotchas](gotchas.md).

Note the sample clients in [`examples/client/`](../examples/client/) do not set a
payer, so every query they submit uses the default. Add
`queryComputePayerAccountId` to `start_protected_query` if more than one candidate
exists.
