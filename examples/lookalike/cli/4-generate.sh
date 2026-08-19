#!/usr/bin/env bash
#
# Generates a lookalike segment. Run by the SEED party, in THEIR account — so this
# is the one script here that uses a different profile.
#
#   SEED_PROFILE=<their-profile> \
#   SEED_URI=s3://<their-bucket>/lookalike-seed/seed_users.jsonl \
#   SEED_ROLE_ARN=<their role that can read it> \
#     ./4-generate.sh <configuredAudienceModelArn> <collaborationId>
#
# Two things that silently produce an empty segment rather than an error:
#
#   * The seed IDs must live in the SAME identifier space as the training table's
#     USER_ID column. Matching is on literal values, so both parties need an agreed
#     identifier — a hashed email, a shared ad ID. Unrelated ID spaces match
#     nothing.
#   * The seed must contain at least min-matching-seed-size unique users (500 by
#     default, set in 2-configure.sh).
#
# Where the output goes is NOT this party's choice: the destination lives on the
# configured model, so the segment lands in the MODEL OWNER's bucket. The seed
# provider says who to look for; the model owner receives and acts on the answer.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

CFG_ARN="${1:-}"
COLLAB_ID="${2:-}"
[ -n "$CFG_ARN" ]  || die "usage: $0 <configuredAudienceModelArn> <collaborationId>"
[ -n "$COLLAB_ID" ] || die "usage: $0 <configuredAudienceModelArn> <collaborationId>"

[ -n "${SEED_PROFILE:-}" ]  || die "set SEED_PROFILE to the seed party's AWS profile"
[ -n "${SEED_URI:-}" ]      || die 'set SEED_URI to the seed file — JSON lines, one {"user_id": "..."} per line'
[ -n "${SEED_ROLE_ARN:-}" ] || die "set SEED_ROLE_ARN to a role in the SEED account that can read SEED_URI"

seed_aws() { aws --profile "$SEED_PROFILE" --region "$REGION" "$@"; }

JOB_NAME="${NAME_PREFIX}-audience-job-${STAMP}"

say "Generating $JOB_NAME"
note "as               $(seed_aws sts get-caller-identity --query Account --output text) (seed party)"
note "configured model $CFG_ARN   <- the model owner's, via the association"
note "seed             $SEED_URI"
note "collaboration    $COLLAB_ID"

# --no-include-seed-in-output keeps the seed IDs out of the result. Since the
# output goes to the MODEL OWNER's bucket, including them would hand the seed
# party's user list to the other side — rarely what anyone intends.
JOB_ARN="$(seed_aws cleanroomsml start-audience-generation-job \
  --name "$JOB_NAME" \
  --collaboration-id "$COLLAB_ID" \
  --configured-audience-model-arn "$CFG_ARN" \
  --seed-audience "{\"dataSource\":{\"s3Uri\":\"${SEED_URI}\"},\"roleArn\":\"${SEED_ROLE_ARN}\"}" \
  --no-include-seed-in-output \
  --query audienceGenerationJobArn --output text)"
note "$JOB_ARN"

say "Polling"
while :; do
  st="$(seed_aws cleanroomsml get-audience-generation-job \
        --audience-generation-job-arn "$JOB_ARN" --query status --output text || true)"
  note "job: ${st:-<unknown>}"
  case "$st" in
    ACTIVE|SUCCESS) break ;;
    CREATE_FAILED|FAILED|CANCELLED)
      seed_aws cleanroomsml get-audience-generation-job \
        --audience-generation-job-arn "$JOB_ARN" --query statusDetails --output json >&2
      die "generation failed — statusDetails above" ;;
  esac
  sleep 60
done

say "Generated"
note "$JOB_ARN"
note ""
note "Next, export it — still YOU, not the model owner. The export is authorised"
note "against this job, which lives in your account, so the owner cannot start it."
note "The destination is theirs regardless, so you will not be able to read it:"
note "  PROFILE=$SEED_PROFILE ./5-export.sh $JOB_ARN <size>"
