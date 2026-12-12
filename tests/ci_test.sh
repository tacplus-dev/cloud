#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci/gitlab-project.gitlab-ci.yml and ci/pin.sh: the file parses; every job runs on the project's runner (tag
# cloud), in the pinned image (the dev GHCR cache path by digest, never a floating tag). The pipelines GitLab makes of it, by its workflow and its jobs' rules
# (`extends` resolved): fmt, validate, tflint, shellcheck, policy and test in every pipeline, so every push and
# merge request, with security on the nightly schedule too, requesting the memory it uses (#126); plan and apply of each stack on main only, never from a merge request or a schedule; no job is
# manual (production is not built: nothing waits for Jody); the nightly schedule has drift and no plan or apply.
# The audit job (#77) alone in the schedule audit's pipeline or one with CLOUD_AUDIT "true", on main, as the read-only hub-audit: billing (#171) follows even a hub finding, both reports in the developer artifact.
# plan:ci first confirms the tacplus-ci pools' runners idle, with the GitLab token (#113). Each apply needs its own plan and applies its saved plan, in its stack's environment, one at a time; the stacks
# run in order (folder, then ci and dev, then gitlab); the jobs that reach GCP have their id_token, and no other job
# does; drift never applies. ci/pin.sh sets CLOUD_COMMIT and nothing else, --check accepts its output and refuses
# any other change, and the jobs refuse an empty CLOUD_COMMIT; ci/lib.sh gives the stacks the parent folder from
# GCP_PARENT_FOLDER, and refuses a job without a valid one, and the dev stack the runners' token adders from
# GCP_RUNNER_TOKEN_ADDERS (#18) and the Google sign-in secrets' adders from GCP_GOOGLE_SIGNIN_ADDERS (#37), and the
# ci stack the Admiral's secret's adders from GCP_ADMIRAL_SECRET_ADDERS (#84), refusing one that is not a member, and the dev stack the quota contact from GCP_QUOTA_CONTACT (#88), refusing one that is not an email. The anthropic stack (#34): its jobs only once the bootstrap rule's IDs are set, beside the
# other stacks, with ID tokens for Anthropic; ci_anthropic gives its provider and the stack the rule, refusing IDs of
# the wrong form. Needs bash and yq.
#
#   tests/ci_test.sh
set -uo pipefail
# The pipeline sets the bootstrap rule's IDs as its own variables (#34); the scenarios below set them, or not, each.
unset ANTHROPIC_FEDERATION_RULE_ID ANTHROPIC_SERVICE_ACCOUNT_ID
# And the audit's (#77): the test job itself runs in a pipeline that may set them.
unset CLOUD_AUDIT CI_PIPELINE_SCHEDULE_DESCRIPTION
here=$(cd "$(dirname "$0")/.." && pwd)
src=$here/ci/gitlab-project.gitlab-ci.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }

yq -e '.' "$src" >/dev/null 2>&1 && ok "the CI file parses" || { echo "FAIL the CI file does not parse"; exit 1; }
# The file with every `extends` resolved as GitLab does (a deep merge, the job's own keys winning), two levels.
ci=$work/resolved.yml
yq '. as $r | with(.[] | select(tag == "!!map" and has("extends")); . = ($r[.extends] * .))' "$src" |
  yq '. as $r | with(.[] | select(tag == "!!map" and has("extends")); . = ($r[.extends] * .))' > "$ci"
q() { yq -r "$1" "$ci"; }

mapfile -t jobs < <(q 'keys | .[] | select(test("^(stages|variables|workflow|default)$|^\\.") | not)')
want="tools,fmt,validate,tflint,shellcheck,policy,test,security,plan:folder,apply:folder,plan:ci,apply:ci,codex-auth,looper-heartbeat-url,plan:dev,apply:dev,plan:gitlab,apply:gitlab,plan:anthropic,apply:anthropic,drift,audit,"
[ "$(printf '%s,' "${jobs[@]}")" = "$want" ] && ok "the jobs: ${jobs[*]}" || fail "the jobs are: ${jobs[*]}"
stages=" $(q '.stages | join(" ")') "
for j in "${jobs[@]}"; do
  [[ $stages == *" $(q ".[\"$j\"].stage") "* ]] || fail "$j: its stage $(q ".[\"$j\"].stage") is not in stages"
  [ "$(q ".[\"$j\"].tags // \"\"")" = "" ] || fail "$j: sets its own tags"
  [ "$(q ".[\"$j\"].image // \"\"")" = "" ] || fail "$j: sets its own image"
done
[ "$(q '.default.tags | join(",")')" = cloud ] && ok "every job runs on the runner tagged cloud" || fail "default tags: $(q '.default.tags')"
# pinned REF: the dev GHCR cache's build image by digest, never a floating or unpinned tag.
pinned() { [[ $1 =~ ^us-central1-docker\.pkg\.dev/tacplus-dev/ghcr/tacplus-dev/tacplus/build@sha256:[0-9a-f]{64}$ ]]; }
image=$(q '.default.image')
if pinned "$image"; then ok "the cached build image is pinned by digest"
else fail "the image is not the cached build image pinned by digest: $image"; fi
b=us-central1-docker.pkg.dev/tacplus-dev/ghcr/tacplus-dev/tacplus/build d=@sha256:$(printf '%064d' 0)
for ref in "$b" "$b:2.6$d" "$b:2.6.14$d" "$b:latest$d" "$b:20261126$d" "$b@sha256:0" \
  "us-central1-docker.pkg.dev/tacplus-dev/ghcr/other/build$d" "ghcr.io/tacplus-dev/tacplus/build$d"; do
  pinned "$ref" && fail "the pin check accepts $ref"
done
pinned "$b$d" && ok "the pin check refuses missing or invalid digests, tags, and other images" ||
  fail "the pin check refuses the cached build image by digest"
# build.lock pins tacplus-dev/build's builds to that same image (#25), read as its plan reads it, and gates.yaml
# gives them the gates to run in it: its full set, the local gate's command.
lock=$(sed -n 's/^build_image:[[:space:]]*"\{0,1\}\([^"[:space:]]*\)"\{0,1\}[[:space:]]*$/\1/p' "$here/build.lock" 2>/dev/null | head -1)
[ "$lock" = "$(q '.default.image')" ] && ok "build.lock pins the CI image" || fail "build.lock's build_image [$lock] is not the CI image $(q '.default.image')"
[ "$(yq -r '.full.run // ""' "$here/gates.yaml" 2>/dev/null)" = "ci/tools.sh && ci/lint.sh all && ci/checks.sh" ] &&
  ok "gates.yaml's full runs the tools, the lint and the checks" || fail "gates.yaml's full: [$(yq -r '.full.run' "$here/gates.yaml" 2>&1)]"

# cond EXPR: whether the rules:if expression EXPR holds under the variables set: clauses joined by &&, each $VAR
# (set and not empty), $VAR == "string", $VAR == $VAR or $VAR =~ /regex/, the forms the file uses. Any other
# form fails the test, so that one the file starts using is added here first. (tacplus-dev/cluster's ci_test.sh.)
cond() {
  local rest=$1 c re_var='^\$([A-Z_]+)$' re_str='^\$([A-Z_]+) == "([^"]*)"$' re_eq='^\$([A-Z_]+) == \$([A-Z_]+)$' re_m='^\$([A-Z_]+) =~ /(.*)/$'
  while [ -n "$rest" ]; do
    c=${rest%% && *}
    [ "$c" = "$rest" ] && rest= || rest=${rest#* && }
    if [[ $c =~ $re_var ]]; then [ -n "${!BASH_REMATCH[1]:-}" ] || return 1
    elif [[ $c =~ $re_str ]]; then [ "${!BASH_REMATCH[1]:-}" = "${BASH_REMATCH[2]}" ] || return 1
    elif [[ $c =~ $re_eq ]]; then [ "${!BASH_REMATCH[1]:-}" = "${!BASH_REMATCH[2]:-}" ] || return 1
    elif [[ $c =~ $re_m ]]; then [[ ${!BASH_REMATCH[1]:-} =~ ${BASH_REMATCH[2]} ]] || return 1
    else echo "cond: an expression this test cannot evaluate: [$c]" >&2; return 2; fi
  done
}
# when PATH: the when of the first of PATH's rules that holds ("never" if none does), on_success if it has no rules.
when() {
  local n i r
  n=$(q "$1.rules | length")
  [ "$n" = 0 ] && { echo on_success; return; }
  for ((i = 0; i < n; i++)); do
    r=0
    [ "$(q "$1.rules[$i].if // \"\"")" = "" ] || { cond "$(q "$1.rules[$i].if")"; r=$?; }
    [ "$r" = 2 ] && return 2
    [ "$r" = 0 ] && { q "$1.rules[$i].when // \"on_success\""; return; }
  done
  echo never
}
# pipeline SOURCE BRANCH [VAR=VALUE...]: the jobs of the pipeline GitLab makes for SOURCE on BRANCH with those
# variables, "JOB:WHEN" each, comma-separated; "none" when the workflow makes no pipeline.
pipeline() {
  (
    unset CI_OPEN_MERGE_REQUESTS CI_COMMIT_REF_PROTECTED
    export CI_PIPELINE_SOURCE=$1 CI_COMMIT_BRANCH=$2; shift 2
    [ "$CI_PIPELINE_SOURCE" = merge_request_event ] && CI_COMMIT_BRANCH=
    # shellcheck disable=SC2163 # each is VAR=VALUE
    for v in "$@"; do export "$v"; done
    [ "$(when .workflow)" = never ] && { echo none; exit; }
    out=
    for j in "${jobs[@]}"; do
      w=$(when ".[\"$j\"]") || exit 1
      [ "$w" = never ] || out+="$j:$w,"
    done
    echo "$out"
  )
}

lint="tools:on_success,fmt:on_success,validate:on_success,tflint:on_success,shellcheck:on_success,policy:on_success,test:on_success,security:on_success,"
stacks="plan:folder:on_success,apply:folder:on_success,plan:ci:on_success,apply:ci:on_success,plan:dev:on_success,apply:dev:on_success,plan:gitlab:on_success,apply:gitlab:on_success,"
check() { # check WHAT WANT SOURCE BRANCH [VAR=VALUE...]
  local what=$1 want=$2 got; shift 2
  got=$(pipeline "$@")
  [ "$got" = "$want" ] && ok "$what" || { fail "$what"; echo "     want $want"; echo "     got  $got"; }
}
check "protected main runs both secret writers" "${lint}${stacks/plan:dev:on_success,/codex-auth:on_success,looper-heartbeat-url:on_success,plan:dev:on_success,}" push main CI_COMMIT_REF_PROTECTED=true
check "an unprotected main does not run either secret writer" "$lint$stacks" push main CI_COMMIT_REF_PROTECTED=false
check "a push to main: the checks, then plan and apply of every stack, none manual" "$lint$stacks" push main
check "a run from the web on main: the same" "$lint$stacks" web main
check "an API run on main: the same" "$lint$stacks" api main
check "a merge request: the checks only" "$lint" merge_request_event ""
check "a push to a branch: the checks only" "$lint" push some-branch
check "a push to a branch with a merge request open: no pipeline (the merge request's runs)" none push some-branch CI_OPEN_MERGE_REQUESTS=1
check "the nightly schedule on main: the checks and drift, no plan or apply" "${lint}drift:on_success," schedule main
check "a schedule on a branch: the checks only" "$lint" schedule some-branch
check "a trigger: no pipeline" none trigger main
anthropic="plan:anthropic:on_success,apply:anthropic:on_success,"
ids=(ANTHROPIC_FEDERATION_RULE_ID=fdrl_01x ANTHROPIC_SERVICE_ACCOUNT_ID=svac_01x)
check "a push to main once the bootstrap rule is set: the anthropic stack too (#34)" "$lint$stacks$anthropic" push main "${ids[@]}"
check "a push to main with the rule but no account: no anthropic stack" "$lint$stacks" push main "${ids[0]}"
check "a merge request once the rule is set: the checks only" "$lint" merge_request_event "" "${ids[@]}"
check "the nightly schedule once the rule is set: the checks and drift" "${lint}drift:on_success," schedule main "${ids[@]}"
# The hub's audit (#77): the hourly schedule audit (by its description: it sets no variable), or a run from the web or
# the API with CLOUD_AUDIT "true", is the audit job alone, on main only; with "false", the form's default, a run from
# the web is the push pipeline, and any other schedule is the nightly's.
audit_schedule=CI_PIPELINE_SCHEDULE_DESCRIPTION=audit
check "the hourly schedule audit on main: the audit job alone (#77)" "audit:on_success," schedule main "$audit_schedule"
check "an audit run from the web on main: the audit job alone" "audit:on_success," web main CLOUD_AUDIT=true
check "an audit run from the API on main: the audit job alone" "audit:on_success," api main CLOUD_AUDIT=true
check "the schedule audit once the bootstrap rule is set: the audit job alone" "audit:on_success," schedule main "$audit_schedule" "${ids[@]}"
check "the schedule audit on a branch: no job (the audit reads on main only)" "" schedule some-branch "$audit_schedule"
check "an audit run from the web on a branch: no job" "" web some-branch CLOUD_AUDIT=true
check "a run from the web with CLOUD_AUDIT false: the pipeline of a push" "$lint$stacks" web main CLOUD_AUDIT=false
check "another schedule on main (the nightly's): the checks and drift" "${lint}drift:on_success," schedule main CI_PIPELINE_SCHEDULE_DESCRIPTION=nightly
[ "$(q '.variables.CLOUD_AUDIT.value')" = false ] && [ "$(q '.variables.CLOUD_AUDIT.options | join(",")')" = false,true ] &&
  ok "CLOUD_AUDIT is false unless a schedule or a run sets it" || fail "CLOUD_AUDIT: $(q '.variables.CLOUD_AUDIT')"
audit_script=$(q '.audit.script | join("\n")')
[ "$(q '.variables.GCP_AUDIT_SA')" = hub-audit@tacplus-ci.iam.gserviceaccount.com ] &&
  [ "$(q '.audit.needs | length')" = 0 ] && [ "$(q '.audit.stage')" = audit ] &&
  [[ $audit_script == *'source ci/lib.sh && ci_audit && log=$(ci_autoscaler_log)'* ]] &&
  [[ $audit_script == *'AUDIT_AUTOSCALER_LOG=$log ci/hub-audit.sh audit "$(ci_region)" $(ci_projects) || rc=$?'*'billing=$(ci_billing) && ci/billing-audit.sh audit $billing'* ]] &&
  [[ $audit_script != *ci_gcp* ]] &&
  [ "$(q '.audit.artifacts.paths | join(",")')" = src/audit/ ] && [ "$(q '.audit.artifacts.when')" = always ] &&
  [ "$(q '.audit.artifacts.access')" = developer ] && [ "$(q '.audit.artifacts.expire_in')" = "30 days" ] &&
  ok "audit: as hub-audit alone, needing no job, reading the autoscaler's log as modules/settings says, then billing (#171), its report the developer artifact src/audit/ for 30 days, kept when it fails" || fail "audit: $(q '.audit')"
# Run the job's script under errexit with the two commands standing in for the reports. Both must run, and a hub
# finding keeps its exit status even when billing also fails.
mkdir -p "$work/audit-job/src/ci"
cat > "$work/audit-job/src/ci/lib.sh" <<'SH'
ci_audit() { :; }
ci_autoscaler_log() { echo false; }
ci_region() { echo us-central1; }
ci_projects() { echo tacplus-ci; }
ci_billing() { echo billing-args; }
SH
for report in hub billing; do
  cat > "$work/audit-job/src/ci/$report-audit.sh" <<'SH'
#!/usr/bin/env bash
echo "${0##*/}" >> "$JOB_CALLS"
case ${0##*/} in hub-audit.sh) exit "$HUB_STATUS" ;; billing-audit.sh) exit "$BILLING_STATUS" ;; esac
SH
  chmod +x "$work/audit-job/src/ci/$report-audit.sh"
done
audit_status() {
  local rc=0
  : > "$work/calls"
  (cd "$work/audit-job" && JOB_CALLS=$work/calls HUB_STATUS=$1 BILLING_STATUS=$2 bash -eu -o pipefail -c "$audit_script") || rc=$?
  [ "$rc" = "$3" ] && [ "$(cat "$work/calls")" = $'hub-audit.sh\nbilling-audit.sh' ]
}
audit_status 0 0 0 && audit_status 7 0 7 && audit_status 0 1 1 && audit_status 7 1 7 &&
  ok "audit runs billing after the hub and preserves the first failure" || fail "audit command order or exit status"
[ "$(q '.variables.ANTHROPIC_FEDERATION_RULE_ID')" = fdrl_01JYRHz8AjGZ7TBcEQL9Eqvo ] && [ "$(q '.variables.ANTHROPIC_SERVICE_ACCOUNT_ID')" = svac_011SKzqJqvTtj2LmUFbbDztN ] &&
  ok "the bootstrap rule and account Jody made are set, so a push to main plans the anthropic stack (#34)" || fail "the bootstrap rule or account is not the one made in the Console (#34)"

for s in folder ci dev gitlab anthropic; do
  p="plan:$s" a="apply:$s"
  [ "$(q ".[\"$a\"].needs | join(\",\")")" = "tools,$p" ] || fail "$a needs $(q ".[\"$a\"].needs | join(\",\")"), not tools and $p"
  [ "$(q ".[\"$a\"].variables.STACK")" = "$s" ] && [ "$(q ".[\"$p\"].variables.STACK")" = "$s" ] || fail "$p or $a is not for the stack $s"
  [[ $(q ".[\"$a\"].script | join(\" \")") == *'ci/tofu.sh apply "$STACK"' ]] || fail "$a does not apply the saved plan: $(q ".[\"$a\"].script")"
  [[ $(q ".[\"$p\"].script | join(\" \")") == *'ci/tofu.sh plan "$STACK"' ]] || fail "$p does not save its plan: $(q ".[\"$p\"].script")"
  [ "$(q ".[\"$p\"].artifacts.paths | join(\",\")")" = "src/plans/" ] && [ "$(q ".[\"$p\"].artifacts.access")" = developer ] ||
    fail "$p: its plan is not an artifact for project members only"
  [ "$(q ".[\"$a\"].environment.name")" = '$STACK' ] && [ "$(q ".[\"$a\"].resource_group")" = 'cloud-$STACK' ] ||
    fail "$a: not in its stack's environment, one at a time"
done
ok "each apply needs its own plan and applies that saved plan, in its environment, one at a time"
# ci after dev (#30): the ci stack reads the dev project's number, for the reader's account's federation.
[ "$(q '.["codex-auth"].stage')" = lint ] && [ "$(q '.["codex-auth"].needs | length')" = 0 ] &&
  ok "the secret writer starts in the first stage without dependencies" || fail "the secret writer must start without dependencies in lint"
[ "$(q '.["looper-heartbeat-url"].needs | join(",")')" = apply:ci ] &&
  [ "$(q '.["looper-heartbeat-url"].rules')" = "$(q '.["codex-auth"].rules')" ] &&
  ok "the heartbeat waits for apply:ci under the Codex writer's rules" || fail "post-apply heartbeat dependency or rules"
writers=$(q 'to_entries | .[] | select(.value | tag == "!!map") | select(.value.script[]? | contains("ci/codex-auth.sh")) | .key')
[ "$writers" = "$(printf '%s\n' codex-auth looper-heartbeat-url)" ] &&
  [ "$(q '.["codex-auth"].resource_group')" = codex-auth ] && [ "$(q '.["looper-heartbeat-url"].resource_group')" = codex-auth ] &&
  ok "only the two serialized writer jobs write versions" || fail "secret writers: $writers"
[ "$(q '.["plan:ci"].needs | join(",")')" = "tools,apply:dev" ] && [ "$(q '.["plan:dev"].needs | join(",")')" = "tools,apply:folder" ] &&
  [ "$(q '.["plan:gitlab"].needs | join(",")')" = "tools,apply:ci" ] && [[ $(q '.["plan:folder"].needs | join(",")') == tools,fmt,validate,tflint,shellcheck,policy,test,security ]] &&
  [ "$(q '.["plan:anthropic"].needs | join(",")')" = "$(q '.["plan:folder"].needs | join(",")')" ] &&
  ok "the order: the checks, folder, dev, ci, then gitlab; anthropic after the checks, needing no other stack" || fail "the order: plan:folder $(q '.["plan:folder"].needs') plan:ci $(q '.["plan:ci"].needs') plan:dev $(q '.["plan:dev"].needs') plan:gitlab $(q '.["plan:gitlab"].needs')"
# The pools' runners idle for a day before the apply that deletes them (#113): plan:ci checks them, with the GitLab
# token, before its plan.
[[ $(q '.["plan:ci"].script | join(" ")') == *'ci_gcp && ci_gitlab && ci/idle-runners.sh && ci/tofu.sh plan "$STACK"' ]] &&
  ok "plan:ci: the pools' runners idle (ci/idle-runners.sh), with the GitLab token, before its plan" ||
  fail "plan:ci: script $(q '.["plan:ci"].script')"
# The drift issue's reader key is tacplus-ci's (#30), and nothing here signs with jody1-328023's.
[ "$(q '.variables.TACPLUS_READER_KMS_KEY')" = projects/tacplus-ci/locations/us-central1/keyRings/looper/cryptoKeys/tacplus-reader ] &&
  ! grep -rn 'jody1-328023/locations/[a-z0-9-]*/keyRings' "$here/ci" "$here/stacks" "$here/modules" &&
  ok "the reader's key is tacplus-ci's tacplus-reader, never jody1-328023's" || fail "the reader's key: $(q '.variables.TACPLUS_READER_KMS_KEY')"

for j in "${jobs[@]}"; do
  case $j in plan:*|apply:*|drift|audit|codex-auth|looper-heartbeat-url) want=yes ;; *) want=no ;; esac
  has=$([ "$(q ".[\"$j\"].id_tokens.GCP_ID_TOKEN.aud // \"\"")" = 'https://iam.googleapis.com/$GCP_WIF_PROVIDER' ] && echo yes || echo no)
  [ "$has" = "$want" ] || fail "$j: id_token $has"
done
ok "only the plan, apply, drift, audit and secret writer jobs have an id_token"
for j in "${jobs[@]}"; do
  case $j in plan:anthropic|apply:anthropic|drift) want=https://api.anthropic.com,https://api.anthropic.com,https://api.anthropic.com ;; *) want= ;; esac
  got=$(q ".[\"$j\"].id_tokens // {} | to_entries | map(select(.key | test(\"^ANTHROPIC\"))) | map(.value.aud) | join(\",\")")
  [ "$got" = "$want" ] || fail "$j: its ID tokens for Anthropic: [$got]"
  [ -z "$want" ] || [[ $(q ".[\"$j\"].script | join(\" \")") == *ci_anthropic* ]] || fail "$j: no ci_anthropic"
done
ok "only the anthropic jobs and drift have ID tokens for Anthropic, three each, and set its credential"
[[ $(q '.drift.script | join(" ")') == *'ci/drift.sh folder ci dev gitlab ${ANTHROPIC_FEDERATION_RULE_ID:+anthropic}' ]] && [[ $(q '.drift.script | join(" ")') != *"tofu.sh apply"* ]] &&
  ok "drift plans every stack and never applies" || fail "drift: $(q '.drift.script')"
[[ $(q '.security.script | join(" ")') == *'--unshallow'*'ci/tools.sh security && ci/security.sh' ]] &&
  [ "$(q '.security.artifacts.paths | join(",")')" = src/security/ ] && [ "$(q '.security.artifacts.when')" = always ] &&
  ok "security scans the full history with the pinned scanners, its report an artifact even when it fails" ||
  fail "security: $(q '.security')"
# #126: building the scanners took 3.5 GiB (3659948Ki at its eviction, pipeline 3126645084) on the infra runner's 1Gi
# default request, and the kubelet evicted it from a node low on memory: it requests what it uses, the runner's
# ceiling (tacplus-dev/cluster gitlab-runner/runners/infra.yaml, memory_*_overwrite_max_allowed 4Gi), as its limit.
[ "$(q '.security.variables.KUBERNETES_MEMORY_REQUEST')" = 4Gi ] && [ "$(q '.security.variables.KUBERNETES_MEMORY_LIMIT')" = 4Gi ] &&
  ok "security requests the 4Gi it uses, as its limit" || fail "security's memory: $(q '.security.variables')"
[ "$(q '[.[] | select(tag == "!!map") | .rules[]? | select(.when == "manual")] | length')" = 0 ] &&
  ok "no job is manual: production is not built, nothing waits for Jody" || fail "a job is manual"

commit=0123456789abcdef0123456789abcdef01234567
"$here/ci/pin.sh" "$commit" > "$work/pinned.yml" || fail "pin.sh $commit failed"
diff <(sed "s/^  CLOUD_COMMIT: \"$commit\"\$/  CLOUD_COMMIT: \"\"/" "$work/pinned.yml") "$src" >/dev/null &&
  ok "pin.sh sets CLOUD_COMMIT and nothing else" || fail "pin.sh changed more than CLOUD_COMMIT"
"$here/ci/pin.sh" --check "$work/pinned.yml" >/dev/null 2>&1 && ok "pin.sh --check accepts its output" || fail "pin.sh --check refused its own output"
sed 's/^  tags: \[cloud\]$/  tags: [other]/' "$work/pinned.yml" > "$work/changed.yml"
"$here/ci/pin.sh" --check "$work/changed.yml" >/dev/null 2>&1 && fail "pin.sh --check accepted a changed file" || ok "pin.sh --check refuses any other change"
"$here/ci/pin.sh" --check "$src" >/dev/null 2>&1 && fail "pin.sh --check accepted an empty CLOUD_COMMIT" || ok "pin.sh --check refuses an empty CLOUD_COMMIT"
"$here/ci/pin.sh" main >/dev/null 2>&1 && fail "pin.sh accepted a branch name" || ok "pin.sh refuses what is not a full commit hash"
(CLOUD_COMMIT="" bash -c "$(q '.default.before_script[0]')" >/dev/null 2>&1) && fail "the jobs ran with an empty CLOUD_COMMIT" ||
  ok "the jobs refuse an empty CLOUD_COMMIT"

# ci/lib.sh's ci_gcp gives the stacks the parent folder from the protected variable GCP_PARENT_FOLDER (never written
# in this repository), and refuses a job without one, or with one that is not a folder's numeric ID, before any
# gcloud runs (a function stands in for gcloud: it is never reached when refused).
gcp() { # gcp [GCP_PARENT_FOLDER]: ci_gcp's TF_VAR_parent_folder, or its refusal
  (
    unset GCP_PARENT_FOLDER TF_VAR_parent_folder
    [ $# = 0 ] || export GCP_PARENT_FOLDER=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_parent_folder:-}"
  )
}
[ "$(gcp 111111111111)" = 111111111111 ] && ok "ci_gcp gives the stacks GCP_PARENT_FOLDER as parent_folder" || fail "ci_gcp's parent_folder: [$(gcp 111111111111)] $(cat "$work/gcp-err")"
[ -z "$(gcp)" ] && grep -q GCP_PARENT_FOLDER "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a job without GCP_PARENT_FOLDER" || fail "ci_gcp without GCP_PARENT_FOLDER: $(cat "$work/gcp-err")"
[ -z "$(gcp folders/111111111111)" ] && grep -q GCP_PARENT_FOLDER "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a GCP_PARENT_FOLDER that is not a numeric ID" || fail "ci_gcp with folders/...: $(cat "$work/gcp-err")"

# ci_gcp gives the dev stack the runners' token adders (#18) from the protected variable GCP_RUNNER_TOKEN_ADDERS
# (members, comma-separated: their accounts are of the host's directory, which this repository never names), as an
# HCL list; none when it is unset or empty; and refuses one that is not a member before any gcloud runs.
adders() { # adders [GCP_RUNNER_TOKEN_ADDERS]: ci_gcp's TF_VAR_runner_token_adders, or its refusal
  (
    unset GCP_RUNNER_TOKEN_ADDERS TF_VAR_runner_token_adders
    [ $# = 0 ] || export GCP_RUNNER_TOKEN_ADDERS=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_runner_token_adders-unset}"
  )
}
[ "$(adders user:a@example.com)" = '["user:a@example.com"]' ] && [ "$(adders 'user:a@example.com, group:b@example.com')" = '["user:a@example.com","group:b@example.com"]' ] &&
  ok "ci_gcp gives the dev stack GCP_RUNNER_TOKEN_ADDERS as runner_token_adders" || fail "ci_gcp's runner_token_adders: [$(adders 'user:a@example.com, group:b@example.com')] $(cat "$work/gcp-err")"
[ "$(adders)" = '[]' ] && [ "$(adders '')" = '[]' ] && ok "ci_gcp gives no adder without GCP_RUNNER_TOKEN_ADDERS" || fail "ci_gcp without GCP_RUNNER_TOKEN_ADDERS: [$(adders)]"
[ -z "$(adders a@example.com)" ] && grep -q GCP_RUNNER_TOKEN_ADDERS "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  [ -z "$(adders 'user:a@example.com"]')" ] && ok "ci_gcp refuses a GCP_RUNNER_TOKEN_ADDERS entry that is not a member" || fail "ci_gcp with a bad adder: $(cat "$work/gcp-err")"

# ci_gcp gives the dev stack the pools' quota contact (#88) from the protected variable GCP_QUOTA_CONTACT, an email:
# who Google asks about a quota increase; unset when the variable is (the policy then refuses the dev plan's
# preferences); and refuses one that is not an email before any gcloud runs.
quota_contact() { # quota_contact [GCP_QUOTA_CONTACT]: ci_gcp's TF_VAR_quota_contact, or its refusal
  (
    unset GCP_QUOTA_CONTACT TF_VAR_quota_contact
    [ $# = 0 ] || export GCP_QUOTA_CONTACT=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_quota_contact-unset}"
  )
}
[ "$(quota_contact a@example.com)" = a@example.com ] && [ "$(quota_contact ' a@example.com ')" = a@example.com ] &&
  ok "ci_gcp gives the dev stack GCP_QUOTA_CONTACT as quota_contact" || fail "ci_gcp's quota_contact: [$(quota_contact a@example.com)] $(cat "$work/gcp-err")"
[ "$(quota_contact)" = unset ] && [ "$(quota_contact '')" = unset ] && ok "ci_gcp gives no quota contact without GCP_QUOTA_CONTACT" || fail "ci_gcp without GCP_QUOTA_CONTACT: [$(quota_contact)]"
[ -z "$(quota_contact user:a@example.com)" ] && grep -q GCP_QUOTA_CONTACT "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  [ -z "$(quota_contact 'a@example.com"')" ] && ok "ci_gcp refuses a GCP_QUOTA_CONTACT that is not an email" || fail "ci_gcp with a bad quota contact: $(cat "$work/gcp-err")"

# ci_gcp gives the dev stack the Google sign-in secrets' adders (#37) from the protected variable
# GCP_GOOGLE_SIGNIN_ADDERS alone, as the runners' token adders: an HCL list, none when it is unset or empty, a refusal
# of one that is not a member before any gcloud.
signin_adders() { # signin_adders [GCP_GOOGLE_SIGNIN_ADDERS]: ci_gcp's TF_VAR_google_signin_adders, or its refusal
  (
    unset GCP_GOOGLE_SIGNIN_ADDERS TF_VAR_google_signin_adders GCP_RUNNER_TOKEN_ADDERS
    [ $# = 0 ] || export GCP_GOOGLE_SIGNIN_ADDERS=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_google_signin_adders-unset} ${TF_VAR_runner_token_adders-unset}"
  )
}
[ "$(signin_adders user:a@example.com)" = '["user:a@example.com"] []' ] && [ "$(signin_adders 'user:a@example.com, group:b@example.com')" = '["user:a@example.com","group:b@example.com"] []' ] &&
  ok "ci_gcp gives the dev stack GCP_GOOGLE_SIGNIN_ADDERS as google_signin_adders, and nobody else" || fail "ci_gcp's google_signin_adders: [$(signin_adders 'user:a@example.com, group:b@example.com')] $(cat "$work/gcp-err")"
[ "$(signin_adders)" = '[] []' ] && [ "$(signin_adders '')" = '[] []' ] && ok "ci_gcp gives no Google sign-in adder without GCP_GOOGLE_SIGNIN_ADDERS" || fail "ci_gcp without GCP_GOOGLE_SIGNIN_ADDERS: [$(signin_adders)]"
[ -z "$(signin_adders a@example.com)" ] && grep -q GCP_GOOGLE_SIGNIN_ADDERS "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a GCP_GOOGLE_SIGNIN_ADDERS entry that is not a member" || fail "ci_gcp with a bad Google sign-in adder: $(cat "$work/gcp-err")"

# ci_gcp gives the ci stack the apps' key importers (#19) from the protected variable GCP_KMS_KEY_IMPORTERS alone, as
# the adders: an HCL list, none when it is unset or empty, a refusal of one that is not a member before any gcloud.
importers() { # importers [GCP_KMS_KEY_IMPORTERS]: ci_gcp's TF_VAR_kms_key_importers, or its refusal
  (
    unset GCP_KMS_KEY_IMPORTERS TF_VAR_kms_key_importers GCP_RUNNER_TOKEN_ADDERS
    [ $# = 0 ] || export GCP_KMS_KEY_IMPORTERS=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_kms_key_importers-unset} ${TF_VAR_runner_token_adders-unset}"
  )
}
[ "$(importers user:a@example.com)" = '["user:a@example.com"] []' ] && [ "$(importers 'user:a@example.com, group:b@example.com')" = '["user:a@example.com","group:b@example.com"] []' ] &&
  ok "ci_gcp gives the ci stack GCP_KMS_KEY_IMPORTERS as kms_key_importers, and nobody else" || fail "ci_gcp's kms_key_importers: [$(importers 'user:a@example.com, group:b@example.com')] $(cat "$work/gcp-err")"
[ "$(importers)" = '[] []' ] && [ "$(importers '')" = '[] []' ] && ok "ci_gcp gives no importer without GCP_KMS_KEY_IMPORTERS" || fail "ci_gcp without GCP_KMS_KEY_IMPORTERS: [$(importers)]"
[ -z "$(importers a@example.com)" ] && grep -q GCP_KMS_KEY_IMPORTERS "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a GCP_KMS_KEY_IMPORTERS entry that is not a member" || fail "ci_gcp with a bad importer: $(cat "$work/gcp-err")"

# ci_gcp gives the ci stack the Admiral's secret's adders (#84) from the protected variable GCP_ADMIRAL_SECRET_ADDERS
# alone, as the importers: an HCL list, none when it is unset or empty, a refusal of one that is not a member before
# any gcloud.
admiral_adders() { # admiral_adders [GCP_ADMIRAL_SECRET_ADDERS]: ci_gcp's TF_VAR_admiral_secret_adders, or its refusal
  (
    unset GCP_ADMIRAL_SECRET_ADDERS TF_VAR_admiral_secret_adders GCP_KMS_KEY_IMPORTERS
    [ $# = 0 ] || export GCP_ADMIRAL_SECRET_ADDERS=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_admiral_secret_adders-unset} ${TF_VAR_kms_key_importers-unset}"
  )
}
[ "$(admiral_adders user:a@example.com)" = '["user:a@example.com"] []' ] && [ "$(admiral_adders 'user:a@example.com, group:b@example.com')" = '["user:a@example.com","group:b@example.com"] []' ] &&
  ok "ci_gcp gives the ci stack GCP_ADMIRAL_SECRET_ADDERS as admiral_secret_adders, and nobody else" || fail "ci_gcp's admiral_secret_adders: [$(admiral_adders 'user:a@example.com, group:b@example.com')] $(cat "$work/gcp-err")"
[ "$(admiral_adders)" = '[] []' ] && [ "$(admiral_adders '')" = '[] []' ] && ok "ci_gcp gives no Admiral's secret adder without GCP_ADMIRAL_SECRET_ADDERS" || fail "ci_gcp without GCP_ADMIRAL_SECRET_ADDERS: [$(admiral_adders)]"
[ -z "$(admiral_adders a@example.com)" ] && grep -q GCP_ADMIRAL_SECRET_ADDERS "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a GCP_ADMIRAL_SECRET_ADDERS entry that is not a member" || fail "ci_gcp with a bad Admiral's secret adder: $(cat "$work/gcp-err")"

# ci_gcp gives the ci stack the billing export's admins (#171) from the protected variable GCP_BILLING_EXPORT_ADMINS
# alone, alike.
billing_admins() { # billing_admins [GCP_BILLING_EXPORT_ADMINS]: ci_gcp's TF_VAR_billing_export_admins, or its refusal
  (
    unset GCP_BILLING_EXPORT_ADMINS TF_VAR_billing_export_admins GCP_ADMIRAL_SECRET_ADDERS
    [ $# = 0 ] || export GCP_BILLING_EXPORT_ADMINS=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=y GCP_DEPLOY_SA=z GCP_PARENT_FOLDER=111111111111 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud ran" >&2; }
    ci_gcp >/dev/null 2>"$work/gcp-err" && echo "${TF_VAR_billing_export_admins-unset} ${TF_VAR_admiral_secret_adders-unset}"
  )
}
[ "$(billing_admins user:a@example.com)" = '["user:a@example.com"] []' ] &&
  ok "ci_gcp gives the ci stack GCP_BILLING_EXPORT_ADMINS as billing_export_admins, and nobody else" || fail "ci_gcp's billing_export_admins: [$(billing_admins user:a@example.com)] $(cat "$work/gcp-err")"
[ "$(billing_admins)" = '[] []' ] && [ "$(billing_admins '')" = '[] []' ] && ok "ci_gcp gives no billing export admin without GCP_BILLING_EXPORT_ADMINS" || fail "ci_gcp without GCP_BILLING_EXPORT_ADMINS: [$(billing_admins)]"
[ -z "$(billing_admins a@example.com)" ] && grep -q GCP_BILLING_EXPORT_ADMINS "$work/gcp-err" && ! grep -q 'gcloud ran' "$work/gcp-err" &&
  ok "ci_gcp refuses a GCP_BILLING_EXPORT_ADMINS entry that is not a member" || fail "ci_gcp with a bad billing export admin: $(cat "$work/gcp-err")"

# ci_audit (#77) federates the job as GCP_AUDIT_SA, hub-audit, alone: no parent folder, no stack's input; and refuses a
# job without its account before any gcloud (a function stands in for gcloud, logging its calls).
audit_login() { # audit_login [GCP_AUDIT_SA]: ci_audit's gcloud calls, or its refusal
  (
    unset GCP_AUDIT_SA GCP_PARENT_FOLDER TF_VAR_parent_folder
    [ $# = 0 ] || export GCP_AUDIT_SA=$1
    export GCP_ID_TOKEN=x GCP_WIF_PROVIDER=projects/1/locations/global/workloadIdentityPools/gitlab-com/providers/tacplus-dev-cloud ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    : > "$work/audit-gcloud"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    gcloud() { echo "gcloud $*" >> "$work/audit-gcloud"; }
    ci_audit >/dev/null 2>"$work/audit-err" && echo "${TF_VAR_parent_folder:-no folder}"
  )
}
[ "$(audit_login hub-audit@tacplus-ci.iam.gserviceaccount.com)" = "no folder" ] &&
  grep -q -- '--service-account=hub-audit@tacplus-ci.iam.gserviceaccount.com' "$work/audit-gcloud" &&
  ! grep -q cloud-admin-pipeline "$work/audit-gcloud" &&
  ok "ci_audit federates the job as hub-audit alone, needing no parent folder" || fail "ci_audit: $(cat "$work/audit-gcloud" "$work/audit-err")"
[ -z "$(audit_login)" ] && grep -q GCP_AUDIT_SA "$work/audit-err" && [ ! -s "$work/audit-gcloud" ] &&
  ok "ci_audit refuses a job without GCP_AUDIT_SA" || fail "ci_audit without GCP_AUDIT_SA: $(cat "$work/audit-err")"

# ci_anthropic (#34) gives the anthropic stack's provider the bootstrap rule as the CI file's variables name it, the
# stack the same as its variable admin, and ci/anthropic-token.sh its directory; and refuses IDs of the wrong form.
anthropic() { # anthropic RULE ACCOUNT: ci_anthropic's TF_VAR_admin, or its refusal
  (
    export ANTHROPIC_ID_TOKEN_1=x ANTHROPIC_ORGANIZATION_ID=deec78e0-a50d-4817-89e4-043b3d94a5a0 ANTHROPIC_FEDERATION_RULE_ID=$1 ANTHROPIC_SERVICE_ACCOUNT_ID=$2 ci_tmp=$work/lib
    mkdir -p "$ci_tmp"
    # shellcheck source=ci/lib.sh
    source "$here/ci/lib.sh"
    ci_anthropic >/dev/null 2>"$work/anthropic-err" && [ -d "$ANTHROPIC_ID_TOKENS_DIR" ] && echo "$TF_VAR_admin"
  )
}
[ "$(anthropic fdrl_01A svac_01B)" = '{organization_id = "deec78e0-a50d-4817-89e4-043b3d94a5a0", federation_rule_id = "fdrl_01A", service_account_id = "svac_01B"}' ] &&
  ok "ci_anthropic gives the stack the bootstrap rule as its variable admin" || fail "ci_anthropic: [$(anthropic fdrl_01A svac_01B)] $(cat "$work/anthropic-err")"
[ -z "$(anthropic '' svac_01B)" ] && [ -z "$(anthropic fdrl_01A 'svac_01B"}')" ] && grep -q ANTHROPIC_SERVICE_ACCOUNT_ID "$work/anthropic-err" &&
  ok "ci_anthropic refuses a missing or malformed rule or account" || fail "ci_anthropic with bad IDs: $(cat "$work/anthropic-err")"
exit "$failed"
