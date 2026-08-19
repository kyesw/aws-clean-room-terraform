#!/usr/bin/env bash
#
# Wraps a trained model with the settings that govern DISCLOSURE, then stops.
# Nothing here is visible to your partner yet — that is 3-associate.sh.
#
#   ./2-configure.sh <audienceModelArn>
#
# The three settings worth deliberating over, all of them privacy decisions:
#
#   SHARED_METRICS      NONE withholds relevance metrics from the partner; ALL
#                       discloses them. Once associated, this is what the partner
#                       learns about model quality.
#   MIN_SEED_SIZE       floor on how many users a seed must contain. Too low and a
#                       partner can probe with a tiny, targeted seed.
#   AUDIENCE_SIZE_BINS  the sizes a segment may be exported at. Export REQUIRES a
#                       size matching one of these, so omitting them blocks export.
#
# Override any of them from the environment; the defaults are conservative.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

MODEL_ARN="${1:-}"
[ -n "$MODEL_ARN" ] || die "usage: $0 <audienceModelArn>   (see ./1-train.sh output)"

SHARED_METRICS="${SHARED_METRICS:-NONE}"
MIN_SEED_SIZE="${MIN_SEED_SIZE:-500}"
AUDIENCE_SIZE_TYPE="${AUDIENCE_SIZE_TYPE:-ABSOLUTE}"
AUDIENCE_SIZE_BINS="${AUDIENCE_SIZE_BINS:-1000,5000,10000}"

OUT_URI="$(tfout audience_output_s3_uri)"
ROLE_ARN="$(aws_ iam get-role --role-name "${NAME_PREFIX}-lookalike-output" \
  --query Role.Arn --output text 2>/dev/null)" \
  || die "no ${NAME_PREFIX}-lookalike-output role. Run ./0-output-role.sh first."

CFG_NAME="${NAME_PREFIX}-configured-audience-model"

say "Configuring $CFG_NAME"
note "model            $MODEL_ARN"
note "output           $OUT_URI"
note "writer role      $ROLE_ARN"
note "shared metrics   $SHARED_METRICS   <- what the partner learns"
note "min seed size    $MIN_SEED_SIZE    <- probing floor"
note "size bins        $AUDIENCE_SIZE_BINS"

# The role may be seconds old. Clean Rooms validates it on this call, and IAM is
# eventually consistent — the same lag that needs a time_sleep in the Terraform
# module. Cheaper to wait than to decode the resulting AccessDenied.
sleep 15

bins_json="[$(echo "$AUDIENCE_SIZE_BINS" | tr -d ' ')]"

CFG_ARN="$(aws_ cleanroomsml create-configured-audience-model \
  --name "$CFG_NAME" \
  --audience-model-arn "$MODEL_ARN" \
  --shared-audience-metrics "$SHARED_METRICS" \
  --min-matching-seed-size "$MIN_SEED_SIZE" \
  --audience-size-config "{\"audienceSizeType\":\"${AUDIENCE_SIZE_TYPE}\",\"audienceSizeBins\":${bins_json}}" \
  --output-config "{\"destination\":{\"s3Destination\":{\"s3Uri\":\"${OUT_URI}\"}},\"roleArn\":\"${ROLE_ARN}\"}" \
  --query configuredAudienceModelArn --output text)"

say "Configured — still private to this account"
note "$CFG_ARN"
note "next: ./3-associate.sh $CFG_ARN"
