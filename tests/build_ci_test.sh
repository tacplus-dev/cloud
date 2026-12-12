#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci/build-ci.sh (#26), which the plan job of the gitlab stack runs before its plan, against a stub curl
# (tests/stub/curl): check passes only when stacks/gitlab/files/build.gitlab-ci.yml is tacplus-dev/looper's
# ci/build.gitlab-ci.yml at the commit the stack names, from GitHub; lint sends it to GitLab's lint of
# tacplus-dev/build (POST /projects/:id/ci/lint, the token in a header file, never on a command line) and fails on an
# invalid file or a refusal; guard (#125) runs apply:gitlab's apply only once GitLab created a manager's build on the
# copy, never with b40b42b's (tacplus-dev/looper#279), and writes the previous file back if it creates none on main
# after it; the stack names a full commit and copies the file, and the pipeline runs check and lint before plan:gitlab
# and its apply under guard. Needs bash, jq.
#
#   tests/build_ci_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export STUB_CURL=$work/curl PATH=$here/tests/stub/curl:$PATH
file=$here/stacks/gitlab/files/build.gitlab-ci.yml
commit=$(sed -n 's/^ *build_ci_commit *= *"\([0-9a-f]*\)"$/\1/p' "$here/stacks/gitlab/main.tf")
reset() { rm -rf "$STUB_CURL"; mkdir -p "$STUB_CURL"; }

[[ $commit =~ ^[0-9a-f]{40}$ ]] && ok "the stack names tacplus-dev/looper's commit in full ($commit)" || fail "build_ci_commit: [$commit]"
grep -qxF '      content        = replace(file("${path.module}/files/build.gitlab-ci.yml"), "sha256:09c6dc06b59dcabf3e9537907aee9eddd6a4d9c353f1cf52661850fb7d0efffe", "sha256:fd5a67a4102c297d31c3bd682f09114725489a5c8ea0517cb6120611984e7ae3")' "$here/stacks/gitlab/main.tf" &&
  ok "the stack renders files/build.gitlab-ci.yml with its image override" || fail "stacks/gitlab/main.tf does not copy files/build.gitlab-ci.yml"
# A job that needs host Docker runs on BUILD_DOCKER_TAGS (tacplus-dev/looper#172): build-docker, which only the build
# pool's runner carries (#70), never the in-cluster build runner's arm64 and build (no Docker socket) (#72).
grep -qxF '  BUILD_DOCKER_TAGS: "arm64, build-docker"' "$file" &&
  ok "the copy sends host Docker jobs to arm64, build-docker, the build pool's runner (#72)" ||
  fail "the copy's BUILD_DOCKER_TAGS: $(grep -F BUILD_DOCKER_TAGS: "$file")"
# The light jobs run on the build-light runner (#100: tacplus-dev/looper#224), on the normal pool, never on a build
# runner's slot: pending, plan, report-pass and report-fail carry arm64 and build-light, and none of them build.
tags_of() { awk -v job="$1:" '$0 == job { in_job = 1; next } in_job && /^[^ #]/ { exit } in_job && /^  tags:/ { sub(/^  tags: */, ""); print; exit }' "$file"; }
for job in pending plan report-pass report-fail; do
  [ "$(tags_of "$job")" = "[arm64, build-light]" ] &&
    ok "the copy runs $job on arm64, build-light, not build (#100)" || fail "the copy's $job tags: [$(tags_of "$job")]"
done
# The child's verdict (#109: tacplus-dev/looper#237): BUILD_CHILD_VERDICT "true" drops report-pass, so it needs an
# image whose looper-build has scan; looper#221's 790b7849 has not, and its builds would never turn green.
if grep -qxF '  BUILD_CHILD_VERDICT: "true"' "$file"; then
  ! grep -qF 'ghcr.io/tacplus-dev/looper@sha256:790b7849' "$file" &&
    ok "the copy's child verdict runs on an image with looper-build scan, not 790b7849 (#109)" ||
    fail "the copy sets BUILD_CHILD_VERDICT \"true\" on the looper image 790b7849, whose child sets no pass"
else
  ok "the copy keeps report-pass and report-fail (BUILD_CHILD_VERDICT not \"true\")"
fi

reset
cp "$file" "$STUB_CURL/raw"
"$here/ci/build-ci.sh" check > "$work/out" 2>&1 &&
  grep -qxF "GET https://raw.githubusercontent.com/tacplus-dev/looper/$commit/ci/build.gitlab-ci.yml" "$STUB_CURL/calls" &&
  ok "check: the copy is tacplus-dev/looper's ci/build.gitlab-ci.yml at that commit" || fail "check, same: $(cat "$work/out" "$STUB_CURL/calls")"
reset
{ cat "$file"; echo "# changed"; } > "$STUB_CURL/raw"
! "$here/ci/build-ci.sh" check > "$work/out" 2>&1 && grep -q 'is not tacplus-dev/looper' "$work/out" &&
  ok "check: a copy that differs is refused" || fail "check, differs: $(cat "$work/out")"
reset
! "$here/ci/build-ci.sh" check > "$work/out" 2>&1 && grep -q 'HTTP 404' "$work/out" &&
  ok "check: a file GitHub does not give is refused" || fail "check, 404: $(cat "$work/out")"

sed 's/sha256:09c6dc06b59dcabf3e9537907aee9eddd6a4d9c353f1cf52661850fb7d0efffe/sha256:fd5a67a4102c297d31c3bd682f09114725489a5c8ea0517cb6120611984e7ae3/g' "$file" > "$work/rendered"
grep -qF 'sha256:fd5a67a4102c297d31c3bd682f09114725489a5c8ea0517cb6120611984e7ae3' "$work/rendered" &&
  grep -qF 'sha256:fd5a67a4102c297d31c3bd682f09114725489a5c8ea0517cb6120611984e7ae3' "$here/stacks/gitlab/main.tf" &&
  ok "the stack uses the looper image with the security scan memory fix" || fail "the release image override is missing"
reset
echo '{"valid": true, "errors": [], "warnings": []}' > "$STUB_CURL/answer"
GITLAB_TOKEN=glpat-secret-stub "$here/ci/build-ci.sh" lint > "$work/out" 2>&1 &&
  grep -qxF "POST https://gitlab.com/api/v4/projects/tacplus-dev%2Fbuild/ci/lint" "$STUB_CURL/calls" &&
  jq -e --rawfile f "$work/rendered" '.content == $f' "$STUB_CURL/body" > /dev/null &&
  ok "lint: GitLab's lint of tacplus-dev/build gets the file, valid passes" || fail "lint, valid: $(cat "$work/out" "$STUB_CURL/calls")"
grep -qxF 'PRIVATE-TOKEN: glpat-secret-stub' "$STUB_CURL/headers" && ! grep -q glpat-secret-stub "$STUB_CURL/calls" "$work/out" &&
  ok "lint: the token in a header file, on no command line and in no output" || fail "lint, token: $(cat "$STUB_CURL/calls" "$work/out")"
reset
echo '{"valid": false, "errors": ["jobs:plan config contains unknown keys: scrip"], "warnings": []}' > "$STUB_CURL/answer"
! GITLAB_TOKEN=x "$here/ci/build-ci.sh" lint > "$work/out" 2>&1 && grep -qF 'unknown keys: scrip' "$work/out" &&
  ok "lint: an invalid file is refused, with GitLab's errors" || fail "lint, invalid: $(cat "$work/out")"
reset
echo '{"message": "403 Forbidden"}' > "$STUB_CURL/answer"
echo 403 > "$STUB_CURL/code"
! GITLAB_TOKEN=x "$here/ci/build-ci.sh" lint > "$work/out" 2>&1 && grep -qF 'HTTP 403' "$work/out" &&
  ok "lint: a refusal fails it" || fail "lint, 403: $(cat "$work/out")"
reset
! env -u GITLAB_TOKEN "$here/ci/build-ci.sh" lint > "$work/out" 2>&1 && [ ! -s "$STUB_CURL/calls" ] &&
  ok "lint: no GITLAB_TOKEN, no call" || fail "lint, no token: $(cat "$work/out")"

# A bump, on a copy of the repository: the copy becomes looper's file at the new commit, and the stack names it.
reset
mkdir -p "$work/repo/stacks/gitlab/files" && cp -r "$here/ci" "$work/repo/" && cp "$here/stacks/gitlab/main.tf" "$work/repo/stacks/gitlab/"
echo "stages: [new]" > "$STUB_CURL/raw"
new=0123456789abcdef0123456789abcdef01234567
"$work/repo/ci/build-ci.sh" update "$new" > "$work/out" 2>&1 && cmp -s "$STUB_CURL/raw" "$work/repo/stacks/gitlab/files/build.gitlab-ci.yml" &&
  grep -qxF "  build_ci_commit = \"$new\"" "$work/repo/stacks/gitlab/main.tf" && [ "$(diff "$here/stacks/gitlab/main.tf" "$work/repo/stacks/gitlab/main.tf" | grep -c '^[<>]')" = 2 ] &&
  grep -qxF "GET https://raw.githubusercontent.com/tacplus-dev/looper/$new/ci/build.gitlab-ci.yml" "$STUB_CURL/calls" &&
  ok "update: the copy and build_ci_commit become the new commit's, nothing else" || fail "update: $(cat "$work/out")"
! "$work/repo/ci/build-ci.sh" update main > "$work/out" 2>&1 && ok "update: a commit not in full is refused" || fail "update main: $(cat "$work/out")"

# guard (#125), on a copy of the repository: the apply runs only once GitLab created a manager's build on the copy, on
# a scratch branch, and after it, if main's file changed, on main, or the previous file goes back. route NAME METHOD
# URL: the stub's answer file for that call (NAME.code its status, NAME.<n> its nth call's).
route() { printf '%s/route/%s' "$STUB_CURL" "$(printf '%s %s' "$1" "$2" | tr -c 'A-Za-z0-9' '_')"; }
api=https://gitlab.com/api/v4/projects/tacplus-dev%2Fbuild
raw=$(route GET "$api/repository/files/.gitlab-ci.yml/raw?ref=main")
trig=$(route POST "$api/trigger/pipeline")
var=$(route GET https://gitlab.com/api/v4/projects/88136765/variables/BUILD_TRIGGER_TOKEN)
guard_reset() { # COPY LIVE: the repository's copy is COPY, tacplus-dev/build's main holds LIVE
  reset; mkdir -p "$STUB_CURL/route"
  cp "$1" "$work/repo/stacks/gitlab/files/build.gitlab-ci.yml"
  cp "$2" "$raw.1"; cp "$2" "$raw.2"
  echo '{"key": "BUILD_TRIGGER_TOKEN", "value": "glptt-trigger-stub"}' > "$var"
  echo '{"id": 4242, "web_url": "https://gitlab.com/tacplus-dev/build/-/pipelines/4242"}' > "$trig"; echo 201 > "$trig.code"
  echo '{"id": "abc"}' > "$STUB_CURL/answer"; echo 201 > "$STUB_CURL/code"
  rm -f "$work/applied"
}
apply_stub=$work/apply
printf '#!/bin/sh\necho "$@" > %s\n' "$work/applied" > "$apply_stub"; chmod +x "$apply_stub"
guard() { CI_JOB_ID=77 GITLAB_TOKEN=glpat-secret-stub "$work/repo/ci/build-ci.sh" guard "$apply_stub" gitlab > "$work/out" 2>&1; }
refused='{"message": {"base": ["The pipeline did not run. Review the workflow:rules"]}}'
b40=$here/tests/fixtures/build-ci/b40b42b.gitlab-ci.yml
grep -qF '    - if: $BUILD_RELEASE && (' "$b40" && ok "the fixture is b40b42b's copy, its bare \$BUILD_RELEASE rule (tacplus-dev/looper#279)" ||
  fail "tests/fixtures/build-ci/b40b42b.gitlab-ci.yml is not b40b42b's copy"
grep -qE 'variable_project = "88136765", variable_key = "BUILD_TRIGGER_TOKEN"' "$here/stacks/gitlab/main.tf" &&
  ok "guard reads the trigger's token from the variable the stack writes it to" || fail "stacks/gitlab/main.tf's trigger is not 88136765's BUILD_TRIGGER_TOKEN"

# The issue's case: b40b42b's copy, which GitLab refused every manager's build on, is never written to main.
guard_reset "$b40" "$file"
echo "$refused" > "$trig"; echo 400 > "$trig.code"
calls() { cat "$STUB_CURL/calls"; }
form_of() { grep -n "^POST $api/trigger/pipeline\$" "$STUB_CURL/calls" | sed -n "${1}p" | cut -d: -f1; }
if guard; then fail "guard, b40b42b: it passed: $(cat "$work/out")"; else
  [ ! -e "$work/applied" ] && ok "guard, b40b42b's copy: GitLab creates no manager's build on it, so the apply does not run" ||
    fail "guard, b40b42b: the apply ran"
  grep -qF 'not applied, tacplus-dev/build keeps its file' "$work/out" && grep -qF 'The pipeline did not run' "$work/out" &&
    ok "guard, b40b42b's copy: it says so, with GitLab's answer" || fail "guard, b40b42b, out: $(cat "$work/out")"
fi
n=$(grep -nxF "POST $api/repository/commits" "$STUB_CURL/calls" | cut -d: -f1)
[ -n "$n" ] && jq -e --rawfile f "$b40" '.branch == "build-ci-try-77" and .start_branch == "main" and
    .actions == [{action: "update", file_path: ".gitlab-ci.yml", content: $f}]' "$STUB_CURL/body.$n" > /dev/null &&
  ok "guard: the copy goes to a scratch branch from main, build-ci-try-<job>" || fail "guard, commit: $(calls; cat "$STUB_CURL/body.${n:-0}")"
! grep -qE "^(PUT|DELETE) $api/repository/files/" "$STUB_CURL/calls" && [ "$(grep -c "^POST $api/repository/commits\$" "$STUB_CURL/calls")" = 1 ] &&
  ok "guard, b40b42b's copy: main's file is never written" || fail "guard, b40b42b, writes: $(calls)"
t=$(form_of 1)
[ -n "$t" ] && [ "$(sort "$STUB_CURL/form.$t")" = "$(printf '%s\n' 'inputs%5Bgates%5D=docs' 'inputs%5Brepo%5D=cloud' \
    "inputs%5Bsha%5D=$(printf '0%.0s' {1..40})" 'inputs%5Bwait%5D=60' ref=build-ci-try-77 token=glptt-trigger-stub | sort)" ] &&
  ok "guard: a manager's land call on the scratch branch, repo-looper's start_build's inputs, of no commit, the trigger's token" ||
  fail "guard, the call: $(cat "$STUB_CURL/form.${t:-0}" 2>&1)"
grep -qxF "DELETE $api/repository/branches/build-ci-try-77" "$STUB_CURL/calls" &&
  ok "guard: the scratch branch is deleted, the build refused too" || fail "guard, branch: $(calls)"
! grep -qF glptt-trigger-stub "$work/out" "$STUB_CURL/calls" "$STUB_CURL/headers" && ! grep -qF glpat-secret-stub "$work/out" "$STUB_CURL/calls" &&
  ok "guard: the tokens in files, on no command line and in no output" || fail "guard, tokens: $(cat "$work/out")"

# A copy GitLab builds on: tried, cancelled, applied, then tried on main, and nothing put back.
guard_reset "$file" "$b40"
cp "$work/rendered" "$raw.2"
guard && [ "$(cat "$work/applied")" = gitlab ] && ok "guard, a copy GitLab builds on: the apply runs" || fail "guard, good: $(cat "$work/out")"
[ "$(grep -cxF "POST $api/pipelines/4242/cancel" "$STUB_CURL/calls")" = 2 ] &&
  [ "$(grep -c "^ref=" "$STUB_CURL/form.$(form_of 2)")" = 1 ] && grep -qxF ref=main "$STUB_CURL/form.$(form_of 2)" &&
  ok "guard: each build cancelled once created, the second on main after the apply" || fail "guard, good, calls: $(calls)"
! grep -qE "^PUT " "$STUB_CURL/calls" && ok "guard, a copy GitLab builds on main: nothing put back" || fail "guard, good, PUT: $(calls)"

# Built on the scratch branch, but not on main after the apply: the previous file goes back, and the job fails.
guard_reset "$file" "$b40"
cp "$work/rendered" "$raw.2"
cp "$trig" "$trig.1"; cp "$trig.code" "$trig.1.code"; echo "$refused" > "$trig.2"; echo 400 > "$trig.2.code"
if guard; then fail "guard, refused on main: it passed: $(cat "$work/out")"; else
  n=$(grep -nxF "PUT $api/repository/files/.gitlab-ci.yml" "$STUB_CURL/calls" | cut -d: -f1)
  [ -n "$n" ] && jq -e --rawfile f "$b40" '.branch == "main" and .content == $f' "$STUB_CURL/body.$n" > /dev/null &&
    grep -qF 'the previous .gitlab-ci.yml is written back' "$work/out" &&
    ok "guard, no build on main after the apply: the previous file is written back, and it fails" || fail "guard, restore: $(cat "$work/out"; calls)"
fi

# Nothing to try: main has the copy; and an apply that wrote nothing is not tried on main.
guard_reset "$file" "$work/rendered"
guard && [ -e "$work/applied" ] && ! grep -qE "trigger/pipeline|repository/commits" "$STUB_CURL/calls" &&
  ok "guard: main has the copy already, the apply runs untried" || fail "guard, same: $(cat "$work/out"; calls)"
guard_reset "$file" "$b40"
guard && [ "$(grep -c "trigger/pipeline" "$STUB_CURL/calls")" = 1 ] && grep -qF 'is as it was' "$work/out" &&
  ok "guard: an apply that left main's file as it was is not tried again" || fail "guard, unchanged: $(cat "$work/out"; calls)"
printf '#!/bin/sh\nexit 3\n' > "$work/fails"; chmod +x "$work/fails"
guard_reset "$file" "$b40"
CI_JOB_ID=77 GITLAB_TOKEN=x "$work/repo/ci/build-ci.sh" guard "$work/fails" > "$work/out" 2>&1; rc=$?
[ "$rc" = 3 ] && ok "guard: the apply's failure is the job's" || fail "guard, failed apply: rc $rc, $(cat "$work/out")"
reset
! env -u GITLAB_TOKEN "$work/repo/ci/build-ci.sh" guard "$apply_stub" > "$work/out" 2>&1 && [ ! -s "$STUB_CURL/calls" ] &&
  ok "guard: no GITLAB_TOKEN, no call, no apply" || fail "guard, no token: $(cat "$work/out")"

# The pipeline: plan:gitlab checks and lints the copy before its plan, so a bad one is never applied.
grep -qF 'ci_gcp && ci_gitlab && ci/build-ci.sh check && ci/build-ci.sh lint && ci/tofu.sh plan "$STACK"' "$here/ci/gitlab-project.gitlab-ci.yml" &&
  ok "plan:gitlab checks and lints it before the plan" || fail "ci/gitlab-project.gitlab-ci.yml: plan:gitlab does not run ci/build-ci.sh check and lint first"
grep -qF 'ci_gcp && ci_gitlab && ci/build-ci.sh guard ci/tofu.sh apply "$STACK"' "$here/ci/gitlab-project.gitlab-ci.yml" &&
  ok "apply:gitlab applies under guard (#125)" || fail "ci/gitlab-project.gitlab-ci.yml: apply:gitlab does not run its apply under ci/build-ci.sh guard"
exit "$failed"
