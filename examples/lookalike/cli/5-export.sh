#!/usr/bin/env bash
#
# Exports a generated segment to S3.
#
#   PROFILE=<seed party's profile> ./5-export.sh <audienceGenerationJobArn> [size]
#
# Run by the SEED PARTY, not the model owner — which is genuinely surprising, so it
# is worth stating plainly. StartAudienceExportJob is authorised against the
# *generation job*, and that job is a resource in the seed party's account. The
# model owner attempting it gets:
#
#   AccessDeniedException: User: ... is not authorized to perform:
#   cleanrooms-ml:StartAudienceExportJob on resource:
#   arn:...:<seed-party-account>:audience-generation-job/...
#   because no resource-based policy allows the ... action
#
# and --manage-resource-policies on the association does not change that.
#
# It does NOT weaken the privacy design, because there is no destination argument —
# the location comes from the configured model's outputConfig. So the seed party
# triggers delivery but cannot choose where it goes, cannot read it once written,
# and the model owner still receives the result. Verified: the exporting account
# gets AccessDenied listing the very prefix it just caused to be written.
#
# `size` must match one of the audience-size bins set in 2-configure.sh. Omit those
# bins and export is impossible, which is why that script always sets them.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

JOB_ARN="${1:-}"
[ -n "$JOB_ARN" ] || die "usage: $0 <audienceGenerationJobArn> [size]"

SIZE="${2:-1000}"
SIZE_TYPE="${AUDIENCE_SIZE_TYPE:-ABSOLUTE}"
OUT_URI="$(tfout audience_output_s3_uri)"

say "Exporting $SIZE ($SIZE_TYPE) users"
note "job     $JOB_ARN"
note "as      $(aws_ sts get-caller-identity --query Account --output text) (the seed party — owns the job)"
note "lands in $OUT_URI  (the MODEL OWNER's bucket, fixed on the configured model)"

aws_ cleanroomsml start-audience-export-job \
  --name "${NAME_PREFIX}-audience-export-${STAMP}" \
  --audience-generation-job-arn "$JOB_ARN" \
  --audience-size "{\"type\":\"${SIZE_TYPE}\",\"value\":${SIZE}}" >/dev/null \
  || die "export failed. Two common causes:

   AccessDeniedException on the audience-generation-job — you are running as the
   model owner. Re-run as the SEED party, which owns the job:
     PROFILE=<their-profile> $0 $JOB_ARN $SIZE

   ValidationException on the size — it must match a bin set in 2-configure.sh,
   and the TYPE must match too. Check both with:
     aws cleanroomsml get-configured-audience-model --profile $PROFILE \\
       --region $REGION --configured-audience-model-arn <arn> \\
       --query audienceSizeConfig"

say "Export started"
note "aws cleanroomsml list-audience-export-jobs --profile $PROFILE --region $REGION"
note "then: aws s3 ls ${OUT_URI} --recursive --profile $PROFILE"
