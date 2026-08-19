#!/usr/bin/env bash
#
# Where is everything? Read-only, safe to run any time.
#
#   ./status.sh
#
# Useful after ^C-ing out of 1-train.sh: training continues server-side.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

say "Terraform (the only declarative piece)"
note "training dataset  $(tfout training_dataset_arn 2>/dev/null || echo '<not applied>')"
note "reader role       $(tfout training_dataset_role_arn 2>/dev/null || echo '-')"
note "output location   $(tfout audience_output_s3_uri 2>/dev/null || echo '-')"

say "CLI-managed"
printf '   writer role       '
aws_ iam get-role --role-name "${NAME_PREFIX}-lookalike-output" \
  --query Role.Arn --output text 2>/dev/null || echo '<not created — run ./0-output-role.sh>'

printf '\n   audience models\n'
aws_ cleanroomsml list-audience-models \
  --query 'audienceModels[].[name,status]' --output text 2>/dev/null \
  | sed 's/^/     /' || echo '     none'

printf '\n   configured models\n'
aws_ cleanroomsml list-configured-audience-models \
  --query 'configuredAudienceModels[].[name,audienceModelArn]' --output text 2>/dev/null \
  | sed 's/^/     /' || echo '     none'

MEMBERSHIP_ID="$(tfout membership_id 2>/dev/null || true)"
if [ -n "${MEMBERSHIP_ID:-}" ]; then
  printf '\n   collaboration associations (what the partner can see)\n'
  aws_ cleanrooms list-configured-audience-model-associations \
    --membership-identifier "$MEMBERSHIP_ID" \
    --query 'configuredAudienceModelAssociationSummaries[].[name,configuredAudienceModelArn]' \
    --output text 2>/dev/null | sed 's/^/     /' || echo '     none'
else
  printf '\n   collaboration associations: membership_id not set, skipping\n'
fi

printf '\n   generation jobs\n'
aws_ cleanroomsml list-audience-generation-jobs \
  --query 'audienceGenerationJobs[].[name,status]' --output text 2>/dev/null \
  | sed 's/^/     /' || echo '     none'

say "Segments written so far"
OUT_URI="$(tfout audience_output_s3_uri 2>/dev/null || true)"
if [ -n "${OUT_URI:-}" ]; then
  aws_ s3 ls "$OUT_URI" --recursive 2>/dev/null | sed 's/^/   /' || note "none yet"
fi
