#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# apply:gitlab's first step (ci/tofu.sh apply gitlab, #124): unlocks each locked runner the saved plan deletes, or
# removes an enablement of, before the apply. GitLab refuses to remove a locked project runner's enablement
# (`DELETE /projects/:id/runners/:runner_id`: 403 Runner is locked), and the stack registers its project runners locked
# (modules/gitlab): pipeline 3126360884 stopped half way on it, until the hub unlocked the pool runners by hand. A
# runner that goes needs no lock, and one that stays and loses an enablement is locked again by the next apply (its
# config says locked). It reads the plan (tofu show -json): every gitlab_user_runner deleted that was locked, and the
# runner of every gitlab_project_runner_enablement deleted; for each, GitLab's runner (GET /runners/:id), and when it
# is locked, PUT /runners/:id locked=false. It says each one, passes when there is none (and then needs no token), and
# fails when a call fails: then no apply, so nothing is half written.
#
#   ci/unlock-runners.sh PLAN_JSON      # GITLAB_TOKEN (ci/lib.sh ci_gitlab); needs bash, curl, jq
set -uo pipefail
api_url=${GITLAB_API_URL:-https://gitlab.com/api/v4}
say() { echo "unlock-runners.sh: $*"; }
die() { say "$*" >&2; exit 1; }
[ $# = 1 ] && [ -f "$1" ] || die "usage: ci/unlock-runners.sh PLAN_JSON (tofu show -json of the saved plan)"
ids=$(jq -r '.resource_changes[]? | select(.change.actions | index("delete"))
  | if .type == "gitlab_user_runner" and .change.before.locked == true then .change.before.id
    elif .type == "gitlab_project_runner_enablement" then .change.before.runner_id
    else empty end | tostring' "$1" | sort -nu) || die "$1 is no plan JSON"
[ -n "$ids" ] || { say "the plan deletes no locked runner and no runner's enablement: nothing to unlock"; exit 0; }
[ -n "${GITLAB_TOKEN:-}" ] || die "no GITLAB_TOKEN (ci/lib.sh ci_gitlab)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
( umask 077; printf 'PRIVATE-TOKEN: %s\n' "$GITLAB_TOKEN" > "$tmp/auth" )

# api METHOD PATH [DATA]: GitLab's HTTP status on stdout, its body in $tmp/body; fails only when it cannot be reached.
api() {
  curl -gsS -X "$1" -o "$tmp/body" -w '%{http_code}' -H @"$tmp/auth" ${3:+--data "$3"} "$api_url$2" ||
    { say "cannot reach $api_url$2" >&2; return 1; }
}

for id in $ids; do
  [[ $id =~ ^[0-9]+$ ]] || die "the plan names a runner [$id] that is no GitLab ID"
  code=$(api GET "/runners/$id") || exit 1
  case $code in
    404) say "runner $id: no longer registered: nothing to unlock"; continue ;;
    2??) ;;
    *) die "GitLab answered GET /runners/$id with HTTP $code: $(head -c 300 "$tmp/body")" ;;
  esac
  what="runner $id ($(jq -r '.description // ""' "$tmp/body"))"
  if ! jq -e '.locked == true' "$tmp/body" > /dev/null; then say "$what: not locked"; continue; fi
  code=$(api PUT "/runners/$id" locked=false) || exit 1
  [[ $code == 2?? ]] && jq -e '.locked == false' "$tmp/body" > /dev/null ||
    die "GitLab answered PUT /runners/$id locked=false with HTTP $code: $(head -c 300 "$tmp/body")"
  say "$what: unlocked, for the apply that deletes it or its enablement"
done
