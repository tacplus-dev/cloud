#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci/tofu.sh against a stub tofu (tests/stub/tofu): plan inits with the lock file read-only, saves the plan
# and its JSON, text and SHA-256, and is refused, with no SHA-256 to apply, when ci/policy.sh refuses the plan;
# apply applies exactly the saved plan (no other argument that could change it), its log in plans/ (OpenTofu's core
# at DEBUG, the providers at INFO: what a provider that stops answering did, #46), and refuses a missing plan or one
# changed since the plan job; gitlab's apply first unlocks the locked runners its saved plan deletes, and applies
# nothing when it cannot (#124); drift never saves, locks or applies, and lists what differs, a failing check too (#34),
# with no change or with some; plan says a failing check; an unknown stack is refused. Needs bash, jq, sha256sum.
#
#   tests/tofu_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
export PATH=$here/tests/stub:$PATH STUB_LOG=$work/log PLANS=$work/plans
# ci/tofu.sh puts its repository's bin/ first in PATH: it runs from a copy of ci/ and stacks/ whose bin/ holds
# only the stub.
mkdir -p "$work/bin" "$work/repo" && ln -s "$here/tests/stub/tofu" "$work/bin/tofu"
cp -r "$here/ci" "$here/stacks" "$work/repo/" && ln -s "$work/bin" "$work/repo/bin"
mkdir -p "$work/repo/modules" && cp -r "$here/modules/settings" "$work/repo/modules/"
find "$work/repo/stacks" -name .terraform -prune -exec rm -rf {} +
tofu_sh=$work/repo/ci/tofu.sh
run() { : > "$STUB_LOG"; "$tofu_sh" "$@" > "$work/out" 2>&1; }

clean='{"resource_changes":[{"address":"module.folder.google_folder.folder[\"ci\"]","type":"google_folder","change":{"actions":["create"],"after":{"display_name":"ci"}}},{"address":"data.x","type":"x","change":{"actions":["read"],"after":{}}}]}'
key='{"resource_changes":[{"address":"google_service_account_key.k","type":"google_service_account_key","change":{"actions":["create"],"after":{}}}]}'
echo "$clean" > "$work/clean.json"; echo "$key" > "$work/key.json"
echo '{"resource_changes":[{"address":"data.x","type":"x","change":{"actions":["read"],"after":{}}}]}' > "$work/none.json"
# A failing check, as tofu show -json gives it: the anthropic stack's bootstrap rule changed in the Console (#34).
checks='"checks":[{"address":{"kind":"check","to_display":"check.admin"},"status":"fail","instances":[{"address":{"to_display":"check.admin"},"status":"fail","problems":[{"message":"The bootstrap rule is no longer a live org:admin rule."},{"message":"Another."}]}]},{"address":{"to_display":"terraform_data.r"},"status":"pass","instances":[{"address":{"to_display":"terraform_data.r"},"status":"pass"}]}]'
echo "{\"resource_changes\":[],$checks}" > "$work/check.json"
echo "${clean%\}},$checks}" > "$work/clean-check.json"

export STUB_PLAN_JSON=$work/clean.json
if run plan folder; then ok "plan folder"; else fail "plan folder: $(cat "$work/out")"; fi
for f in folder.tfplan folder.json folder.txt folder.tfplan.sha256; do [ -s "$PLANS/$f" ] || fail "plan saved no plans/$f"; done
grep -q '^folder init .*-lockfile=readonly' "$STUB_LOG" && ok "init reads the lock file only" || fail "init: $(grep init "$STUB_LOG")"
grep -q "^folder plan .*-out=$PLANS/folder.tfplan" "$STUB_LOG" && ok "the plan is saved" || fail "plan: $(grep plan "$STUB_LOG")"
grep -q '1 change(s)' "$work/out" && ok "the plan's changes are counted (reads are not changes)" || fail "the count: $(tail -1 "$work/out")"

if run apply folder; then ok "apply folder"; else fail "apply folder: $(cat "$work/out")"; fi
[ "$(grep ' apply ' "$STUB_LOG")" = "folder apply -input=false -lock-timeout=10m -no-color $PLANS/folder.tfplan" ] &&
  ok "apply applies the saved plan, and only it" || fail "apply ran: $(grep apply "$STUB_LOG")"
[ "$(cat "$PLANS/folder.apply.log" 2>/dev/null)" = "TF_LOG= TF_LOG_CORE=DEBUG TF_LOG_PROVIDER=INFO" ] &&
  ok "apply logs OpenTofu's core at DEBUG, the providers at INFO, to plans/<stack>.apply.log (#46)" || fail "apply log: $(cat "$PLANS/folder.apply.log" 2>&1)"

echo "changed" >> "$PLANS/folder.tfplan"
if run apply folder; then fail "apply of a changed plan ran"; else
  grep -q 'not the plan the plan job saved' "$work/out" && ok "a plan changed since the plan job is refused" || fail "refused why: $(cat "$work/out")"; fi
grep -q ' apply ' "$STUB_LOG" && fail "tofu apply ran on a changed plan"
if run apply ci; then fail "apply without a plan ran"; else
  grep -q 'no saved plan' "$work/out" && ok "apply without a saved plan is refused" || fail "refused why: $(cat "$work/out")"; fi

export STUB_PLAN_JSON=$work/key.json
rm -f "$PLANS"/dev.*
if run plan dev; then fail "a plan creating a key passed"; else
  grep -q 'is refused (ci/policy.sh)' "$work/out" && ok "a plan ci/policy.sh refuses fails" || fail "refused why: $(cat "$work/out")"; fi
[ -e "$PLANS/dev.tfplan.sha256" ] && fail "a refused plan has a SHA-256: apply would run it" || ok "a refused plan cannot be applied"
mv "$work/repo/modules/settings" "$work/settings"
if STUB_PLAN_JSON=$work/key.json run plan dev; then fail "a plan passed when the policy could not read the region"; else
  [ ! -e "$PLANS/dev.tfplan.sha256" ] && ok "a policy region lookup failure refuses the plan" || fail "a policy region lookup failure left a SHA-256"; fi
mv "$work/settings" "$work/repo/modules/settings"

export STUB_PLAN_JSON=$work/clean.json PLAN_SUMMARY=$work/summary
: > "$PLAN_SUMMARY"
STUB_PLAN_JSON=$work/none.json STUB_PLAN_RC=0 run drift folder && [ ! -s "$PLAN_SUMMARY" ] && ok "drift: none" || fail "drift with no change: $(cat "$work/out" "$PLAN_SUMMARY")"
STUB_PLAN_RC=2 run drift folder && [ "$(cat "$PLAN_SUMMARY")" = 'folder: create module.folder.google_folder.folder["ci"]' ] &&
  ok "drift lists what differs" || fail "drift summary: $(cat "$PLAN_SUMMARY")"
grep -q ' plan .*-lock=false .*-detailed-exitcode' "$STUB_LOG" && ! grep -q ' apply ' "$STUB_LOG" && ! grep -q "out=$PLANS" "$STUB_LOG" &&
  ok "drift neither locks, saves nor applies" || fail "drift ran: $(cat "$STUB_LOG")"
: > "$PLAN_SUMMARY"
STUB_PLAN_RC=1 run drift ci && grep -q '^ci: the plan failed' "$PLAN_SUMMARY" && ok "a failed drift plan is reported" || fail "drift failure: $(cat "$PLAN_SUMMARY")"
: > "$PLAN_SUMMARY"
STUB_PLAN_JSON=$work/check.json STUB_PLAN_RC=0 run drift anthropic &&
  [ "$(cat "$PLAN_SUMMARY")" = 'anthropic: check check.admin failed: The bootstrap rule is no longer a live org:admin rule.; Another.' ] &&
  ok "drift lists a failing check with no change (#34)" || fail "drift of a failing check: $(cat "$work/out" "$PLAN_SUMMARY")"
: > "$PLAN_SUMMARY"
STUB_PLAN_JSON=$work/clean-check.json STUB_PLAN_RC=2 run drift folder && [ "$(wc -l < "$PLAN_SUMMARY")" = 2 ] &&
  grep -q '^folder: create ' "$PLAN_SUMMARY" && grep -q '^folder: check check.admin failed' "$PLAN_SUMMARY" &&
  ok "drift lists a failing check beside the changes" || fail "drift of changes and a failing check: $(cat "$PLAN_SUMMARY")"
STUB_PLAN_JSON=$work/clean-check.json run plan ci && grep -q '^ci: check check.admin failed' "$work/out" && grep -q '1 change(s)' "$work/out" &&
  ok "plan says a failing check, and counts it as no change" || fail "plan of a failing check: $(cat "$work/out")"

# The gitlab stack's apply unlocks the locked runners its plan deletes first (#124), against the stub GitLab
# (tests/stub/gitlab), and applies nothing when it cannot.
retire='{"resource_changes":[{"address":"module.gitlab.gitlab_user_runner.runner[\"cluster\"]","type":"gitlab_user_runner","change":{"actions":["delete"],"before":{"id":"58534920","locked":true}}}]}'
echo "$retire" > "$work/retire.json"
export STUB_GITLAB=$work/gitlab-api GITLAB_TOKEN=glpat-the-token
mkdir -p "$STUB_GITLAB" && : > "$STUB_GITLAB/calls" && : > "$STUB_GITLAB/data"
echo '{"GET /runners/58534920":{"body":{"id":58534920,"locked":true}},"PUT /runners/58534920":{"body":{"id":58534920,"locked":false}}}' > "$STUB_GITLAB/api.json"
STUB_PLAN_JSON=$work/retire.json run plan gitlab || fail "plan gitlab: $(cat "$work/out")"
if PATH=$here/tests/stub/gitlab:$PATH STUB_PLAN_JSON=$work/retire.json run apply gitlab; then ok "apply gitlab"; else fail "apply gitlab: $(cat "$work/out")"; fi
[ "$(cat "$STUB_GITLAB/data")" = 'PUT /runners/58534920 locked=false' ] && grep -q '^gitlab show -json ' "$STUB_LOG" &&
  [ "$(grep -c ' apply ' "$STUB_LOG")" = 1 ] &&
  ok "apply gitlab unlocks the locked runner its saved plan deletes, then applies (#124)" || fail "apply gitlab: $(cat "$STUB_GITLAB/data" "$STUB_LOG")"
echo '{"GET /runners/58534920":{"body":{"id":58534920,"locked":true}},"PUT /runners/58534920":{"status":403,"body":{"message":"403 Forbidden"}}}' > "$STUB_GITLAB/api.json"
if PATH=$here/tests/stub/gitlab:$PATH STUB_PLAN_JSON=$work/retire.json run apply gitlab; then fail "apply gitlab with a refused unlock ran"; else
  ! grep -q ' apply ' "$STUB_LOG" && grep -q 'not unlocked: nothing applied' "$work/out" &&
    ok "a refused unlock: nothing applied" || fail "a refused unlock: $(cat "$work/out" "$STUB_LOG")"; fi
STUB_PLAN_JSON=$work/clean.json run plan folder && run apply folder && ! grep -q ' show ' "$STUB_LOG" &&
  ok "another stack's apply reads no runner" || fail "apply folder: $(cat "$work/out" "$STUB_LOG")"

run plan ../folder && fail "a stack outside stacks/ ran" || ok "an unknown stack is refused"
run destroy folder && fail "destroy ran" || ok "no other command (destroy) exists"
exit "$failed"
