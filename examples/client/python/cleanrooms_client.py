#!/usr/bin/env python3
"""
Minimal AWS Clean Rooms client — running an analysis, without the console.

Terraform builds the collaboration; it cannot run a query. StartProtectedQuery,
GetProtectedQuery and the rest have no CloudFormation or Terraform representation,
by design — a query is an operation, not a resource. This file is the smallest
thing that covers the whole loop, and is meant to be COPIED AND EDITED rather than
imported as a library.

    pip install -r requirements.txt
    export AWS_PROFILE=... AWS_REGION=...

    python3 cleanrooms_client.py discover                 # what can I run, and where
    python3 cleanrooms_client.py sql "SELECT ..."          # ad hoc SQL
    python3 cleanrooms_client.py template <templateArn>    # an approved analysis
    python3 cleanrooms_client.py history                   # past runs
    python3 cleanrooms_client.py results <queryId>         # one run's rows
    python3 cleanrooms_client.py cancel <queryId>

Credentials come from the normal boto3 chain, so the creator and the member run the
identical file against their own accounts.
"""

import csv
import io
import os
import sys
import time

import boto3

REGION = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION")

# Optional. With exactly one active membership this file finds it itself, so a
# freshly applied collaboration needs no IDs pasted anywhere.
MEMBERSHIP_ID = os.environ.get("CR_MEMBERSHIP_ID")

cleanrooms = boto3.client("cleanrooms", region_name=REGION)
s3 = boto3.client("s3", region_name=REGION)


# --------------------------------------------------------------------------------
# Finding the handle
# --------------------------------------------------------------------------------
def membership_id():
    """Every query-time API is scoped to a MEMBERSHIP, never a collaboration.

    A collaboration you have been invited to but not joined has no membership and
    nothing to query against. There is no accept-invitation API: creating the
    membership (Terraform) *is* accepting.
    """
    if MEMBERSHIP_ID:
        return MEMBERSHIP_ID
    active = [
        m
        for m in cleanrooms.list_memberships()["membershipSummaries"]
        if m["status"] == "ACTIVE"
    ]
    if not active:
        sys.exit("no ACTIVE membership. Has the membership been created?")
    if len(active) > 1:
        names = ", ".join(f"{m['id']} ({m['collaborationName']})" for m in active)
        sys.exit(f"several memberships; set CR_MEMBERSHIP_ID to one of: {names}")
    return active[0]["id"]


def discover():
    """Everything you need before writing a query."""
    mid = membership_id()
    m = cleanrooms.get_membership(membershipIdentifier=mid)["membership"]
    print(f"membership   {mid}  ({m['status']})")
    print(f"collaboration {m['collaborationId']}  {m['collaborationName']}")

    # Abilities are granted by the creator at invitation time and are
    # replacement-only. Without CAN_QUERY, submitting anything is refused.
    print(f"abilities    {m.get('memberAbilities') or '[] (data contributor only)'}")

    out = (m.get("defaultResultConfiguration") or {}).get("outputConfiguration", {})
    if "s3" in out:
        s = out["s3"]
        print(f"results      s3://{s['bucket']}/{s.get('keyPrefix','')} as {s['resultFormat']}")

    # THE NAME IN YOUR SQL IS THIS ONE. It is the configured table ASSOCIATION
    # name chosen when the table was brought into the collaboration — usually
    # neither the Glue table name nor the configured table name.
    print("\ntables you may reference in SQL:")
    for s in cleanrooms.list_schemas(
        collaborationIdentifier=m["collaborationId"], schemaType="TABLE"
    )["schemaSummaries"]:
        rules = ",".join(s.get("analysisRuleTypes") or []) or "none"
        print(f"  {s['name']:<24} {rules:<12} from {s['creatorAccountId']}")

    # An approved analysis. Being listed does NOT make it runnable: templates may
    # only reference tables whose analysis rule is CUSTOM. Point one at an
    # AGGREGATION or LIST table and StartProtectedQuery rejects it outright with
    # "have an analysis rule type other than Custom".
    print("\nanalysis templates (CUSTOM-rule tables only):")
    tpls = cleanrooms.list_collaboration_analysis_templates(
        collaborationIdentifier=m["collaborationId"]
    )["collaborationAnalysisTemplateSummaries"]
    for t in tpls:
        print(f"  {t['name']:<24} {t['arn']}")
    if not tpls:
        print("  (none — use ad hoc SQL)")


# --------------------------------------------------------------------------------
# Submitting
# --------------------------------------------------------------------------------
def start(sql_parameters):
    """Submit and return the query id. `type` only ever takes SQL.

    Note the two distinct ways an analysis can be refused, which are easy to
    conflate:

      * REJECTED HERE, synchronously, as a ValidationException — the request itself
        is invalid. Nothing runs and nothing is billed.
      * ACCEPTED here and later FAILED — the analysis rule or the SQL engine
        refused it. Compute has been billed by then. See wait().
    """
    try:
        q = cleanrooms.start_protected_query(
            type="SQL",
            membershipIdentifier=membership_id(),
            sqlParameters=sql_parameters,
            # Omit resultConfiguration to use the membership default, which is what
            # Terraform set. Overriding it changes the bucket but NOT the role Clean
            # Rooms writes with — there is no roleArn here — so naming a bucket that
            # role cannot write to runs the query, bills the compute, and fails at
            # the very end.
        )["protectedQuery"]
    except cleanrooms.exceptions.ValidationException as e:
        sys.exit(f"rejected before running (nothing billed):\n  {e.response['Error']['Message']}")
    except cleanrooms.exceptions.AccessDeniedException as e:
        sys.exit(
            f"access denied:\n  {e.response['Error']['Message']}\n"
            "  Check you hold CAN_QUERY — see `discover` — and that IAM grants "
            "cleanrooms:StartProtectedQuery."
        )
    print(f"submitted {q['id']}")
    return q["id"]


def run_sql(query_string):
    """Ad hoc SQL. This is how you query AGGREGATION and LIST tables."""
    return start({"queryString": query_string})


def run_template(template_arn, parameters=None):
    """An approved analysis. `parameters` are the template's own, all strings."""
    p = {"analysisTemplateArn": template_arn}
    if parameters:
        p["parameters"] = {k: str(v) for k, v in parameters.items()}
    return start(p)


def wait(query_id, poll_seconds=10, timeout_seconds=1800):
    """There are no waiters for this service, so poll.

    SUBMITTED means queued; STARTED means compute is running. TIMED_OUT is the
    service giving up, which is not the same as this loop giving up while the query
    is still running server-side.
    """
    deadline = time.time() + timeout_seconds
    while True:
        q = cleanrooms.get_protected_query(
            membershipIdentifier=membership_id(), protectedQueryIdentifier=query_id
        )["protectedQuery"]
        status = q["status"]
        if status in ("SUCCESS", "FAILED", "CANCELLED", "TIMED_OUT"):
            ms = (q.get("statistics") or {}).get("totalDurationInMillis")
            print(f"{status}" + (f" in {ms/1000:.1f}s" if ms else ""))
            if status != "SUCCESS":
                # A FAILED query is a NORMAL outcome, and compute has already been
                # billed. The message is the analysis rule or the SQL engine
                # explaining a refusal — e.g. "Aggregate on star is not supported
                # when querying tables with differential privacy turned on".
                err = q.get("error") or {}
                print(f"  {err.get('message', '(no message)')}", file=sys.stderr)
            return q
        print(f"  {status}...")
        if time.time() > deadline:
            sys.exit(f"gave up waiting; query {query_id} is still running server-side")
        time.sleep(poll_seconds)


# --------------------------------------------------------------------------------
# Reading results
# --------------------------------------------------------------------------------
def fetch(query_id, limit=20):
    """Results come back through S3, not the API response.

    `result.output.s3.location` is a PREFIX, not a file — even with
    singleFileOutput. It also holds a zero-byte `_SUCCESS` marker, so filter.
    """
    q = cleanrooms.get_protected_query(
        membershipIdentifier=membership_id(), protectedQueryIdentifier=query_id
    )["protectedQuery"]
    if q["status"] != "SUCCESS":
        sys.exit(f"query is {q['status']}, no results")

    output = (q.get("result") or {}).get("output") or {}
    if "memberList" in output:
        # Results were delivered to another member. The querying account genuinely
        # cannot read them; there is no location to fetch.
        accounts = [m["accountId"] for m in output["memberList"]]
        sys.exit(f"results went to other members ({', '.join(accounts)}), not to you")

    location = output["s3"]["location"]              # s3://bucket/prefix/<queryId>/
    bucket, _, prefix = location[len("s3://"):].partition("/")

    objects = [
        o
        for o in s3.list_objects_v2(Bucket=bucket, Prefix=prefix).get("Contents", [])
        if o["Size"] > 0 and not o["Key"].endswith("_SUCCESS")
    ]
    if not objects:
        sys.exit(f"no result objects under {location}")

    fmt = q["resultConfiguration"]["outputConfiguration"]["s3"]["resultFormat"]
    print(f"{len(objects)} object(s), {fmt}, under {location}")

    if fmt != "CSV":
        # PARQUET is the other option. Reading it needs pyarrow or pandas; left out
        # deliberately so this file has one dependency.
        for o in objects:
            print(f"  s3://{bucket}/{o['Key']}")
        return

    for o in objects:
        body = s3.get_object(Bucket=bucket, Key=o["Key"])["Body"].read()
        rows = list(csv.reader(io.StringIO(body.decode("utf-8"))))
        for i, row in enumerate(rows[: limit + 1]):
            print("  " + " | ".join(row))
            if i == 0:
                # Columns you did not alias come back as column__0, column__1...
                # so always write `SELECT c.segment AS segment`.
                pass
        if len(rows) > limit + 1:
            print(f"  ... {len(rows) - limit - 1} more rows")


def history(limit=10):
    for q in cleanrooms.list_protected_queries(
        membershipIdentifier=membership_id(), maxResults=limit
    )["protectedQueries"]:
        print(f"  {q['createTime']:%Y-%m-%d %H:%M}  {q['status']:<10} {q['id']}")


def cancel(query_id):
    cleanrooms.update_protected_query(
        membershipIdentifier=membership_id(),
        protectedQueryIdentifier=query_id,
        targetStatus="CANCELLED",
    )
    print(f"cancelled {query_id}")


# --------------------------------------------------------------------------------
def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return
    cmd, args = argv[0], argv[1:]
    if cmd == "discover":
        discover()
    elif cmd == "sql":
        if not args:
            sys.exit('usage: sql "SELECT ..."')
        qid = run_sql(args[0])
        if wait(qid)["status"] == "SUCCESS":
            fetch(qid)
    elif cmd == "template":
        if not args:
            sys.exit("usage: template <analysisTemplateArn> [k=v ...]")
        params = dict(a.split("=", 1) for a in args[1:])
        qid = run_template(args[0], params or None)
        if wait(qid)["status"] == "SUCCESS":
            fetch(qid)
    elif cmd == "results":
        fetch(args[0])
    elif cmd == "history":
        history()
    elif cmd == "cancel":
        cancel(args[0])
    else:
        sys.exit(f"unknown command {cmd!r}; see --help")


if __name__ == "__main__":
    main(sys.argv[1:])
