#!/usr/bin/env bash
#
# Shares the configured model into the collaboration. THIS is the first step your
# partner can observe — everything before it was private to this account, which is
# why you can train, inspect and only then decide to share.
#
#   ./3-associate.sh <configuredAudienceModelArn> [membershipId]
#
# membershipId defaults to the membership_id set in ../terraform.tfvars. That
# variable is read by no Terraform resource; it exists only for this command,
# which is the clearest evidence that this root is independent of the
# collaboration.
#
# Note what this is NOT: the partner does not receive the model, the training data,
# or the segment. They receive the right to invoke the model with a seed.
set -euo pipefail
. "$(dirname "$0")/_common.sh"

CFG_ARN="${1:-}"
[ -n "$CFG_ARN" ] || die "usage: $0 <configuredAudienceModelArn> [membershipId]"

MEMBERSHIP_ID="${2:-$(tfout membership_id 2>/dev/null || true)}"
[ -n "${MEMBERSHIP_ID:-}" ] || die "no membership id.
   Pass it as \$2, or set membership_id in ../terraform.tfvars:
     cd ../../collaboration/creator && terraform output -raw membership_id"

# Underscores and letters only in practice — the same naming quirk that bites
# analysis templates. Hyphens are rejected.
ASSOC_NAME="${ASSOC_NAME:-$(echo "${NAME_PREFIX}_lookalike" | tr '-' '_')}"

say "Associating into the collaboration"
note "configured model  $CFG_ARN"
note "membership        $MEMBERSHIP_ID"
note "association name  $ASSOC_NAME"

# manage-resource-policies lets Clean Rooms write the cross-account resource
# policy that permits the partner to invoke the model. Managing it by hand is
# possible and rarely worth it.
aws_ cleanrooms create-configured-audience-model-association \
  --membership-identifier "$MEMBERSHIP_ID" \
  --configured-audience-model-arn "$CFG_ARN" \
  --configured-audience-model-association-name "$ASSOC_NAME" \
  --manage-resource-policies \
  --query 'configuredAudienceModelAssociation.[id,arn]' --output text

say "Shared"
note "Your partner can now see it with:"
note "  aws cleanrooms list-collaboration-configured-audience-model-associations \\"
note "    --collaboration-identifier <collaboration id>"
note ""
note "Terraform does NOT track this association: no drift detection, and"
note "'terraform destroy' will not remove it. Add it to your teardown checklist."
