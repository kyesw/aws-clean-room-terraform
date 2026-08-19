#!/usr/bin/env bash
# Shared helpers. Sourced by the numbered scripts; not run directly.
#
# Everything is derived from `terraform output` in the parent root, so no script
# here contains an account ID, ARN, bucket or profile. That keeps them portable
# between environments and keeps account IDs out of version control.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Deliberately no jq: the AWS CLI's --query covers everything needed here, and one
# less dependency matters in a script a customer will run on an unknown machine.
tfout() {
  terraform -chdir="$ROOT" output -raw "$1" 2>/dev/null || {
    echo "error: no '$1' output. Has 'terraform apply' run in $ROOT?" >&2
    return 1
  }
}

PROFILE="${PROFILE:-$(tfout aws_profile)}"
REGION="${REGION:-$(tfout aws_region)}"

# Every script prefixes its calls with this, so PROFILE/REGION can be overridden
# from the environment without editing anything.
aws_() { aws --profile "$PROFILE" --region "$REGION" "$@"; }

NAME_PREFIX="${NAME_PREFIX:-cr-test}"

say()  { printf '\n== %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
die()  { printf '\nerror: %s\n' "$*" >&2; exit 1; }

# Clean Rooms ML resource names must be unique and models are immutable, so a
# retrain needs a fresh name. Dates rather than counters keep them sortable and
# make it obvious when a model was last trained.
#
# Pass a date to reproduce a name: STAMP=2026-08-19 ./1-train.sh
STAMP="${STAMP:-$(date -u +%Y-%m-%d)}"

# Polls a Clean Rooms ML resource until it leaves its *_PENDING/IN_PROGRESS state.
# $1 = describing command as a string, $2 = human label.
wait_for_status() {
  local cmd="$1" label="$2" status="" i=0
  while :; do
    status="$(eval "$cmd" || true)"
    case "$status" in
      ACTIVE|CREATE_FAILED|FAILED|SUCCESS|CANCELLED|"") ;;
      *) : ;;
    esac
    printf '   %s: %s\n' "$label" "${status:-<unknown>}"
    case "$status" in
      ACTIVE|SUCCESS)                 return 0 ;;
      CREATE_FAILED|FAILED|CANCELLED) return 1 ;;
    esac
    i=$((i + 1))
    # Training is measured in hours, so a slow poll is correct. 2 min x 720 = 24h,
    # which is the documented worst case for a lookalike model.
    [ "$i" -gt 720 ] && die "$label still not finished after 24h"
    sleep 120
  done
}
