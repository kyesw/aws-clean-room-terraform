#!/usr/bin/env bash
#
# Creates the IAM role Clean Rooms ML assumes to WRITE lookalike segments to S3.
#
# Why this is a script and not Terraform: it belongs to the same operational chain
# as the model itself, and every other link in that chain (audience model,
# configured model, association) has no CloudFormation resource type. Keeping the
# whole chain in one place beats splitting it across two tools for one resource.
#
# If you would rather manage it declaratively, it is an ordinary aws_iam_role —
# move it into ../main.tf and delete this script.
#
#   ./0-output-role.sh
#
# Idempotent: re-running updates the policy and leaves the role alone.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

ROLE_NAME="${NAME_PREFIX}-lookalike-output"
BUCKET_URI="$(tfout audience_output_s3_uri)"          # s3://bucket/prefix/
BUCKET="${BUCKET_URI#s3://}"; BUCKET="${BUCKET%%/*}"  # bucket
PREFIX="${BUCKET_URI#s3://"$BUCKET"/}"; PREFIX="${PREFIX%/}"
ACCOUNT="$(aws_ sts get-caller-identity --query Account --output text)"
KMS_KEY="$(tfout kms_key_arn 2>/dev/null || true)"

say "Role $ROLE_NAME -> ${BUCKET_URI}"

# Trust: only Clean Rooms ML, only on behalf of this account, and only when acting
# for a configured audience model.
#
# Both conditions use the *IfExists* forms because the service does not always
# populate SourceAccount and SourceArn, and the hard forms would then deny
# legitimate calls — the same trap documented for the table access role. This is
# the shape AWS documents for this exact role:
#   https://docs.aws.amazon.com/clean-rooms/latest/userguide/ml-roles.html
# It only bites at export time, which is late enough to be an unpleasant surprise.
TRUST=$(cat <<JSON
{"Version":"2012-10-17","Statement":[{
  "Sid":"AllowCleanRoomsMLWriteSegments",
  "Effect":"Allow",
  "Principal":{"Service":"cleanrooms-ml.amazonaws.com"},
  "Action":"sts:AssumeRole",
  "Condition":{
    "StringEqualsIfExists":{"aws:SourceAccount":"${ACCOUNT}"},
    "ArnLikeIfExists":{"aws:SourceArn":"arn:aws:cleanrooms-ml:${REGION}:${ACCOUNT}:configured-audience-model/*"}
  }
}]}
JSON
)

# Scoped to the output prefix, not the whole bucket: the training data lives in the
# same bucket and this role has no business reading it.
KMS_STMT=""
if [ -n "${KMS_KEY:-}" ] && [ "$KMS_KEY" != "null" ]; then
  KMS_STMT=$(cat <<JSON
,{"Sid":"EncryptSegments","Effect":"Allow",
  "Action":["kms:Encrypt","kms:Decrypt","kms:GenerateDataKey","kms:DescribeKey"],
  "Resource":"${KMS_KEY}"}
JSON
)
  note "bucket is KMS encrypted; granting kms:GenerateDataKey on the key"
else
  note "no KMS key; assuming SSE-S3"
fi

PERMS=$(cat <<JSON
{"Version":"2012-10-17","Statement":[
  {"Sid":"WriteSegments","Effect":"Allow",
   "Action":["s3:PutObject","s3:AbortMultipartUpload"],
   "Resource":"arn:aws:s3:::${BUCKET}/${PREFIX}/*"},
  {"Sid":"InspectBucket","Effect":"Allow",
   "Action":["s3:ListBucket","s3:GetBucketLocation"],
   "Resource":"arn:aws:s3:::${BUCKET}"}
  ${KMS_STMT}
]}
JSON
)

if aws_ iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  note "role exists; updating trust policy"
  aws_ iam update-assume-role-policy --role-name "$ROLE_NAME" \
    --policy-document "$TRUST" >/dev/null
else
  aws_ iam create-role --role-name "$ROLE_NAME" \
    --description "Lets AWS Clean Rooms ML write lookalike segments for ${NAME_PREFIX}" \
    --assume-role-policy-document "$TRUST" \
    --tags "Key=ManagedBy,Value=cli" "Key=Project,Value=${NAME_PREFIX}" >/dev/null
  note "role created"
fi

aws_ iam put-role-policy --role-name "$ROLE_NAME" \
  --policy-name write-segments --policy-document "$PERMS"
note "policy write-segments attached"

ROLE_ARN="$(aws_ iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)"
say "Done"
note "$ROLE_ARN"
note "IAM is eventually consistent — 2-configure.sh waits before using it."
