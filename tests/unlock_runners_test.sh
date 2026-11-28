#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci/unlock-runners.sh (#124), apply:gitlab's first step, against a stub GitLab API (tests/stub/gitlab), on the
# plan of pipeline 3126360884: the retired pool runners 58534920 and 58534922, project runners registered locked, each
# deleted with its enablement on tacplus-dev/cloud (88513714), whose removal GitLab refused (403 Runner is locked)
# until the hub unlocked them by hand. It unlocks each locked runner the plan deletes or removes an enablement of
# (PUT /runners/:id locked=false), once, so the apply needs no hand step; it leaves alone a runner already unlocked or
# gone, a runner the plan keeps, and a deleted runner that was not locked; it passes with nothing to unlock, needing no
# token then; it fails on a failed call (then no apply); its token goes in a header file only. Needs bash, jq.
#
#   tests/unlock_runners_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export STUB_GITLAB=$work/api PATH=$here/tests/stub/gitlab:$PATH GITLAB_TOKEN=glpat-the-token
mkdir -p "$STUB_GITLAB"
run() { : > "$STUB_GITLAB/calls"; : > "$STUB_GITLAB/data"; : > "$STUB_GITLAB/headers"; "$here/ci/unlock-runners.sh" "$1" > "$work/out" 2>&1; }
said() { grep -qF "$1" "$work/out"; }

# change ADDRESS TYPE ACTIONS BEFORE: one resource change, as tofu show -json gives it.
change() { jq -nc --arg a "$1" --arg t "$2" --argjson x "$3" --argjson b "$4" '{address: $a, type: $t, change: {actions: $x, before: $b}}'; }
plan() { jq -s '{resource_changes: .}' > "$work/$1.json"; }
# Pipeline 3126360884's plan: the cluster and deploy pools' runners, locked, deleted with their enablements; the
# shared pool's, a group runner, never locked; the in-cluster infra runner kept.
{
  change 'module.gitlab.gitlab_user_runner.runner["cluster"]' gitlab_user_runner '["delete"]' '{"id": "58534920", "locked": true}'
  change 'module.gitlab.gitlab_user_runner.runner["deploy"]' gitlab_user_runner '["delete"]' '{"id": "58534922", "locked": true}'
  change 'module.gitlab.gitlab_user_runner.runner["shared"]' gitlab_user_runner '["delete"]' '{"id": "58534900", "locked": false}'
  change 'module.gitlab.gitlab_user_runner.runner["infra"]' gitlab_user_runner '["no-op"]' '{"id": "58534930", "locked": false}'
  change 'module.gitlab.gitlab_project_runner_enablement.also["cluster:tacplus-dev/cloud"]' gitlab_project_runner_enablement '["delete"]' '{"project": "88513714", "runner_id": 58534920}'
  change 'module.gitlab.gitlab_project_runner_enablement.also["deploy:tacplus-dev/cloud"]' gitlab_project_runner_enablement '["delete"]' '{"project": "88513714", "runner_id": 58534922}'
} | plan retire
# runner ID LOCKED: GitLab's answer to GET /runners/ID.
runner() { jq -nc --argjson id "$1" --argjson l "$2" '{body: {id: $id, description: "tacplus-ci \($id)", locked: $l, runner_type: "project_type"}}'; }
world() {
  jq -n --argjson a "$(runner 58534920 true)" --argjson b "$(runner 58534922 true)" '{
    "GET /runners/58534920": $a, "GET /runners/58534922": $b,
    "PUT /runners/58534920": {body: ($a.body + {locked: false})}, "PUT /runners/58534922": {body: ($b.body + {locked: false})}
  }' > "$STUB_GITLAB/api.json"
}
set_answer() { jq --arg k "$1" --argjson a "$2" '.[$k] = $a' "$STUB_GITLAB/api.json" > "$work/api.next" && mv "$work/api.next" "$STUB_GITLAB/api.json"; }

world
if run "$work/retire.json"; then ok "pipeline 3126360884's plan: passes"; else fail "the retirement: $(cat "$work/out")"; fi
[ "$(cat "$STUB_GITLAB/data")" = "$(printf '%s\n' 'PUT /runners/58534920 locked=false' 'PUT /runners/58534922 locked=false')" ] &&
  said "runner 58534920 (tacplus-ci 58534920): unlocked" && said "runner 58534922 (tacplus-ci 58534922): unlocked" &&
  ok "the two locked runners are unlocked before the apply, once each: no hand step (#124)" ||
  fail "the unlocks: $(cat "$STUB_GITLAB/data") $(cat "$work/out")"
! grep -q '/runners/5853490[0-9]\|/runners/58534930' "$STUB_GITLAB/calls" &&
  ok "a deleted runner never locked and a runner kept: not asked for" || fail "the calls: $(cat "$STUB_GITLAB/calls")"
grep -qxF 'PRIVATE-TOKEN: glpat-the-token' "$STUB_GITLAB/headers" && ! grep -q glpat "$STUB_GITLAB/calls" "$work/out" &&
  ok "the token goes in a header file only" || fail "the token: headers $(cat "$STUB_GITLAB/headers")"

# An enablement removed alone, its runner kept (and locked again by the next apply, its config's).
change 'module.gitlab.gitlab_project_runner_enablement.also["cluster:tacplus-dev/cloud"]' gitlab_project_runner_enablement '["delete"]' '{"project": "88513714", "runner_id": 58534920}' | plan enablement
world
run "$work/enablement.json" && [ "$(cat "$STUB_GITLAB/data")" = 'PUT /runners/58534920 locked=false' ] &&
  ok "an enablement removed alone: its runner unlocked" || fail "an enablement alone: $(cat "$STUB_GITLAB/data") $(cat "$work/out")"

world
set_answer "GET /runners/58534920" "$(runner 58534920 false)"
set_answer "GET /runners/58534922" '{"status": 404, "body": {"message": "404 Not found"}}'
run "$work/retire.json" && [ ! -s "$STUB_GITLAB/data" ] && said "runner 58534920 (tacplus-ci 58534920): not locked" &&
  said "runner 58534922: no longer registered" &&
  ok "a runner unlocked already (the hub's hand step), or gone: nothing to do" || fail "unlocked or gone: $(cat "$STUB_GITLAB/data") $(cat "$work/out")"

world
set_answer "PUT /runners/58534922" '{"status": 403, "body": {"message": "403 Forbidden"}}'
if run "$work/retire.json"; then fail "a refused unlock: passed: $(cat "$work/out")"; else
  said "PUT /runners/58534922 locked=false with HTTP 403" && ok "a refused unlock: fails, so no apply" || fail "a refused unlock: $(cat "$work/out")"
fi
world
set_answer "GET /runners/58534920" '{"status": 500, "body": {"message": "500 Internal Server Error"}}'
if run "$work/retire.json"; then fail "a failed read: passed"; else
  said "GET /runners/58534920 with HTTP 500" && ok "a failed read: fails" || fail "a failed read: $(cat "$work/out")"
fi

change 'module.gitlab.gitlab_user_runner.runner["nightly"]' gitlab_user_runner '["create"]' null | plan none
GITLAB_TOKEN='' run "$work/none.json" && [ ! -s "$STUB_GITLAB/calls" ] && said "nothing to unlock" &&
  ok "no runner deleted: passes, with no call and no token" || fail "nothing to unlock: $(cat "$work/out")"
world
if GITLAB_TOKEN='' run "$work/retire.json"; then fail "without a token: passed"; else
  said "no GITLAB_TOKEN" && ok "something to unlock, without a token: refused" || fail "without a token: $(cat "$work/out")"
fi

[ "$failed" = 0 ] && echo "unlock_runners_test: all passed" || { echo "unlock_runners_test: failed"; exit 1; }
