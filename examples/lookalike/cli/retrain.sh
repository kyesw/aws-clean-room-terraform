#!/usr/bin/env bash
#
# Retrains without disturbing your partner.
#
#   ./retrain.sh <configuredAudienceModelArn>
#
# There is no update-audience-model: a trained model is immutable. Retraining means
# training a NEW model and repointing the existing configured model at it. Because
# the configured model's ARN never changes, the collaboration association is
# untouched and the partner silently gets the new model — no re-association, no
# coordination, no interruption.
#
# Terraform is not involved at all. The training dataset names a Glue TABLE, so
# fresh data arriving in the same S3 prefix is picked up with no config change.
#
# AWS suggests retraining weekly. To schedule it, wrap this in Step Functions
# rather than Lambda — training runs for hours and will outlive any Lambda timeout.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

CFG_ARN="${1:-}"
[ -n "$CFG_ARN" ] || die "usage: $0 <configuredAudienceModelArn>"

OLD_MODEL="$(aws_ cleanroomsml get-configured-audience-model \
  --configured-audience-model-arn "$CFG_ARN" \
  --query audienceModelArn --output text)"

say "Retraining behind $CFG_ARN"
note "current model $OLD_MODEL"

"$(dirname "$0")/1-train.sh"

NEW_MODEL="$(aws_ cleanroomsml list-audience-models \
  --query "audienceModels[?name=='${NAME_PREFIX}-audience-model-${STAMP}'].audienceModelArn" \
  --output text)"
[ -n "$NEW_MODEL" ] || die "could not find the newly trained model"

say "Repointing the configured model"
note "$OLD_MODEL"
note "  -> $NEW_MODEL"
aws_ cleanroomsml update-configured-audience-model \
  --configured-audience-model-arn "$CFG_ARN" \
  --audience-model-arn "$NEW_MODEL" >/dev/null
note "done — the partner's association never changed"

# Deliberately not automatic. Deletes sit in DELETE_PENDING for a minute or two and
# hold the name while they do, so a scheduled job that blocks on this can wedge.
# Keeping the previous model also gives you something to roll back to.
say "Old model left in place"
note "Roll back:  aws cleanroomsml update-configured-audience-model \\"
note "              --profile $PROFILE --region $REGION \\"
note "              --configured-audience-model-arn $CFG_ARN \\"
note "              --audience-model-arn $OLD_MODEL"
note ""
note "Retire it once you are satisfied:"
note "  aws cleanroomsml delete-audience-model --profile $PROFILE --region $REGION \\"
note "    --audience-model-arn $OLD_MODEL"
