#!/usr/bin/env bash
#
# Creates the IAM role Clean Rooms ML assumes to READ a seed audience from S3.
#
# Run by the SEED PARTY, in THEIR account. That is the whole reason this script is
# standalone and does not source _common.sh: the seed party is usually a different
# organisation, with no copy of ../terraform.tfstate to read outputs from. It takes
# everything as environment variables and contains no ARN of its own.
#
#   SEED_PROFILE=<their-profile> \
#   REGION=ap-northeast-2 \
#   SEED_URI=s3://<their-bucket>/lookalike-seed/seed_users.jsonl \
#   SEED_KMS_KEY_ARN=<key protecting it, omit for SSE-S3> \
#     ./0b-seed-role.sh
#
# Prints the role ARN to pass to 4-generate.sh as SEED_ROLE_ARN.
#
# Idempotent: re-running updates the policy and leaves the role alone.
set -euo pipefail

say()  { printf '\n== %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
die()  { printf '\nerror: %s\n' "$*" >&2; exit 1; }

[ -n "${SEED_PROFILE:-}" ] || die "set SEED_PROFILE to the seed party's AWS profile"
[ -n "${SEED_URI:-}" ]     || die 'set SEED_URI to the seed file, e.g. s3://bucket/lookalike-seed/seed_users.jsonl'
REGION="${REGION:-}"
[ -n "$REGION" ]           || die "set REGION to the collaboration's Region"

NAME_PREFIX="${NAME_PREFIX:-cr-test}"
ROLE_NAME="${SEED_ROLE_NAME:-${NAME_PREFIX}-lookalike-seed}"

seed_aws() { aws --profile "$SEED_PROFILE" --region "$REGION" "$@"; }

# s3://bucket/prefix/file.jsonl -> bucket, prefix
BUCKET="${SEED_URI#s3://}"; BUCKET="${BUCKET%%/*}"
KEY="${SEED_URI#s3://"$BUCKET"/}"
PREFIX="${KEY%/*}"
[ "$PREFIX" != "$KEY" ] || PREFIX=""   # seed sitting at the bucket root

ACCOUNT="$(seed_aws sts get-caller-identity --query Account --output text)"

say "Role $ROLE_NAME -> ${SEED_URI}"
note "account $ACCOUNT (the seed party's)"
note "bucket  $BUCKET"
note "prefix  ${PREFIX:-<bucket root>}"

# Trust, verbatim from the shape AWS documents for the read-seed role:
#   https://docs.aws.amazon.com/clean-rooms/latest/userguide/ml-roles.html
#
# Two details are easy to get wrong, and both deny legitimate calls if guessed:
#
#   * SourceAccount is the SEED party's own account, not the model owner's. The
#     seed party calls StartAudienceGenerationJob, so the service acts on its
#     behalf even though the model belongs to the other side.
#   * SourceArn is an audience-generation-job ARN — again in the seed party's
#     account — NOT the configured-audience-model ARN it names in the call.
#
# Both use the *IfExists* forms because the service does not always populate them,
# and the hard forms would then deny. That is AWS's own documented tradeoff: it
# weakens the confused-deputy guard when the keys are absent, in exchange for not
# breaking valid calls. The permissions policy below is the real boundary.
TRUST=$(cat <<JSON
{"Version":"2012-10-17","Statement":[{
  "Sid":"AllowCleanRoomsMLReadSeed",
  "Effect":"Allow",
  "Principal":{"Service":"cleanrooms-ml.amazonaws.com"},
  "Action":"sts:AssumeRole",
  "Condition":{
    "StringEqualsIfExists":{"aws:SourceAccount":"${ACCOUNT}"},
    "ArnLikeIfExists":{"aws:SourceArn":"arn:aws:cleanrooms-ml:${REGION}:${ACCOUNT}:audience-generation-job/*"}
  }
}]}
JSON
)

# Read-only, and scoped to the seed prefix rather than the bucket: the seed bucket
# normally also holds the analytics tables this role has no business reading.
#
# s3:ResourceAccount pins the bucket to this account, so a mistyped SEED_URI
# pointing at someone else's bucket fails closed rather than reaching for it.
if [ -n "$PREFIX" ]; then
  OBJ_ARN="arn:aws:s3:::${BUCKET}/${PREFIX}/*"
else
  OBJ_ARN="arn:aws:s3:::${BUCKET}/*"
fi

# Deliberately NO ArnLike on kms:EncryptionContext:aws:s3:arn, which the AWS
# example includes. With S3 Bucket Keys enabled the encryption context is the
# BUCKET ARN, not the object ARN, so a condition written against the object form
# fails to match and decrypt is denied — with a KMS AccessDenied that names
# nothing useful. The S3 statements above already bound this role to one prefix.
KMS_STMT=""
if [ -n "${SEED_KMS_KEY_ARN:-}" ] && [ "$SEED_KMS_KEY_ARN" != "null" ]; then
  KMS_STMT=$(cat <<JSON
,{"Sid":"DecryptSeed","Effect":"Allow",
  "Action":["kms:Decrypt","kms:DescribeKey"],
  "Resource":"${SEED_KMS_KEY_ARN}"}
JSON
)
  note "seed is KMS encrypted; granting kms:Decrypt on the key"
else
  note "no KMS key; assuming SSE-S3"
fi

PERMS=$(cat <<JSON
{"Version":"2012-10-17","Statement":[
  {"Sid":"ReadSeed","Effect":"Allow",
   "Action":["s3:GetObject"],
   "Resource":"${OBJ_ARN}",
   "Condition":{"StringEquals":{"s3:ResourceAccount":"${ACCOUNT}"}}},
  {"Sid":"InspectBucket","Effect":"Allow",
   "Action":["s3:ListBucket","s3:GetBucketLocation"],
   "Resource":"arn:aws:s3:::${BUCKET}",
   "Condition":{"StringEquals":{"s3:ResourceAccount":"${ACCOUNT}"}}}
  ${KMS_STMT}
]}
JSON
)

if seed_aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  note "role exists; updating trust policy"
  seed_aws iam update-assume-role-policy --role-name "$ROLE_NAME" \
    --policy-document "$TRUST" >/dev/null
else
  seed_aws iam create-role --role-name "$ROLE_NAME" \
    --description "Lets AWS Clean Rooms ML read the lookalike seed for ${NAME_PREFIX}" \
    --assume-role-policy-document "$TRUST" \
    --tags "Key=ManagedBy,Value=cli" "Key=Project,Value=${NAME_PREFIX}" >/dev/null
  note "role created"
fi

seed_aws iam put-role-policy --role-name "$ROLE_NAME" \
  --policy-name read-seed --policy-document "$PERMS"
note "policy read-seed attached"

ROLE_ARN="$(seed_aws iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)"
say "Done"
note "$ROLE_ARN"
note ""
note "Pass it to 4-generate.sh:"
note "  SEED_PROFILE=$SEED_PROFILE SEED_URI=$SEED_URI \\"
note "  SEED_ROLE_ARN=$ROLE_ARN \\"
note "    ./4-generate.sh <configuredAudienceModelArn> <collaborationId>"
note ""
note "IAM is eventually consistent. If the generation job fails immediately with"
note "AccessDenied, wait a minute and re-run it — the role is fine."
