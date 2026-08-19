#!/usr/bin/env bash
#
# Trains the lookalike model on the population registered by Terraform.
#
#   ./1-train.sh
#
# Takes HOURS — AWS documents up to 24 for the deep neural network. This script
# polls to completion; ^C is safe, the training continues server-side and
# ./status.sh will pick it up again.
#
# The model name is date-stamped because a trained model is immutable: retraining
# means creating a new one (see ./retrain.sh), and names must be unique.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

DATASET_ARN="$(tfout training_dataset_arn)"
TRAIN_ROLE="$(tfout training_dataset_role_arn)"
MODEL_NAME="${NAME_PREFIX}-audience-model-${STAMP}"

# ---------------------------------------------------------------------------
# Pre-flight
#
# Both of these fail LATE and with misleading messages, so they are worth 2
# seconds up front. The Lake Formation one cost two full failed training runs
# before CloudTrail revealed the real cause.
# ---------------------------------------------------------------------------
say "Pre-flight"

if err="$(aws_ glue get-database --name default 2>&1 >/dev/null)"; then
  note "default Glue database readable"
else
  case "$err" in
    *"Insufficient Lake Formation permission"*)
      cat >&2 <<EOF

   FAIL: Lake Formation manages the 'default' Glue database.

   Clean Rooms ML reads 'default' during training — nothing to do with your data —
   and Lake Formation will deny it no matter what the IAM role allows. Training
   fails ~5 minutes in with "Unable to access glue resources ... the required Glue
   table", which points at entirely the wrong resource.

   A Lake Formation DATA LAKE ADMIN must run (an ordinary admin cannot):

     aws lakeformation grant-permissions --profile $PROFILE --region $REGION \\
       --principal DataLakePrincipalIdentifier=$TRAIN_ROLE \\
       --resource '{"Database":{"Name":"default"}}' \\
       --permissions DESCRIBE

   Check who they are with:
     aws lakeformation get-data-lake-settings --profile $PROFILE --region $REGION \\
       --query 'DataLakeSettings.DataLakeAdmins'
EOF
      die "resolve the Lake Formation grant, then re-run"
      ;;
    *EntityNotFound*|*NotFound*)
      note "default Glue database does not exist — fine, nothing to deny" ;;
    *)
      note "could not check 'default' ($err); continuing" ;;
  esac
fi

# A CREATE_FAILED model keeps its name, and deletes linger in DELETE_PENDING for a
# minute or two, so a same-name retry fails with ConflictException. Say so plainly
# rather than letting the API error be the explanation.
if aws_ cleanroomsml list-audience-models \
     --query "audienceModels[?name=='${MODEL_NAME}'].status" --output text | grep -q .; then
  die "an audience model named ${MODEL_NAME} already exists.
   Delete it first (deletes take a minute or two to release the name), or use
   STAMP=$(date -u +%Y-%m-%d)-2 $0"
fi

say "Training ${MODEL_NAME}"
note "population: $DATASET_ARN"
MODEL_ARN="$(aws_ cleanroomsml create-audience-model \
  --name "$MODEL_NAME" \
  --training-dataset-arn "$DATASET_ARN" \
  --query audienceModelArn --output text)"
note "$MODEL_ARN"

say "Polling — hours, not minutes. ^C is safe; use ./status.sh to resume watching."
if wait_for_status \
     "aws --profile $PROFILE --region $REGION cleanroomsml get-audience-model \
        --audience-model-arn $MODEL_ARN --query status --output text" \
     "training"; then
  say "Trained"
  note "$MODEL_ARN"
  note "next: ./2-configure.sh $MODEL_ARN"
else
  aws_ cleanroomsml get-audience-model --audience-model-arn "$MODEL_ARN" \
    --query statusDetails --output json >&2
  die "training failed — statusDetails above carries the real reason"
fi
