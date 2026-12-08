#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# tacplus-dev/build's .gitlab-ci.yml (#26): the gitlab stack writes stacks/gitlab/files/build.gitlab-ci.yml to that
# project's main, and the file is tacplus-dev/looper's ci/build.gitlab-ci.yml at the commit the stack names
# (build_ci_commit), copied as is. The plan job of the gitlab stack runs check and lint before its plan, so a copy
# that differs, or that GitLab cannot read, is never applied (tacplus-dev/looper#94: one GitLab could not read failed
# every pipeline of its project).
#
#   ci/build-ci.sh check            # the copy is looper's file at build_ci_commit (from GitHub, no credential)
#   ci/build-ci.sh lint             # GitLab's lint of the copy in tacplus-dev/build (POST /projects/:id/ci/lint), with
#                                   # GITLAB_TOKEN (ci/lib.sh ci_gitlab): fails on an invalid file or a refusal
#   ci/build-ci.sh update COMMIT    # a bump: the copy becomes looper's file at COMMIT, and build_ci_commit COMMIT
#   ci/build-ci.sh guard CMD...     # apply:gitlab's: CMD (the apply) only once GitLab created a manager's build on
#                                   # the copy, and the previous file back if it creates none on main after it (#125)
#
# A copy GitLab reads can still refuse every build: tacplus-dev/looper#279's workflow rules (b40b42b) passed check and
# lint, and from its apply on 2026-11-28 GitLab refused every manager's build for 35 minutes (#125). So guard, with
# GITLAB_TOKEN, when the copy differs from tacplus-dev/build's main: commits it to a scratch branch of tacplus-dev/build
# (build-ci-try-<job>, from main), starts a manager's land build there with its real call (POST trigger/pipeline with
# BUILD_TRIGGER_TOKEN, read from tacplus-dev/looper's variable, and the inputs repo-looper's start_build sends: repo,
# sha, gates, wait), of a commit that does not exist (forty zeros: no status to set, nothing to build) on the cheapest
# set, cancels it once created and deletes the branch. No pipeline: CMD does not run and nothing is written. After
# CMD, if the file on main changed, the same build on main: none, and the previous file is written back.
#
# Needs curl, jq.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
stack=$here/stacks/gitlab/main.tf
copy=$here/stacks/gitlab/files/build.gitlab-ci.yml
project=tacplus-dev%2Fbuild
gitlab=https://gitlab.com/api/v4
api=$gitlab/projects/$project
# The trigger's token: the looper project's variable the gitlab stack writes (its build.trigger).
trigger_project=88136765 trigger_key=BUILD_TRIGGER_TOKEN
die() { echo "build-ci.sh: $*" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# fetch COMMIT FILE: looper's ci/build.gitlab-ci.yml at COMMIT into FILE.
fetch() {
  local url=https://raw.githubusercontent.com/tacplus-dev/looper/$1/ci/build.gitlab-ci.yml code
  code=$(curl -sS -o "$2" -w '%{http_code}' "$url") || die "cannot fetch $url"
  [ "$code" = 200 ] || die "GitHub answered $url with HTTP $code"
}

# live FILE: tacplus-dev/build's .gitlab-ci.yml on main into FILE; prints 1, or 0 when it has none.
live() {
  local code
  code=$(curl -sS -o "$1" -w '%{http_code}' -H @"$tmp/auth" "$api/repository/files/.gitlab-ci.yml/raw?ref=main") ||
    die "cannot reach $api/repository/files/.gitlab-ci.yml"
  case $code in
    200) echo 1 ;;
    404) echo 0 ;;
    *) die "GitLab answered GET $api/repository/files/.gitlab-ci.yml/raw with HTTP $code: $(head -c 300 "$1")" ;;
  esac
}

# try_build REF: a manager's land build on REF, as repo-looper's start_build calls it, of no commit (forty zeros), on the
# cheapest set, cancelled once created; fails, with GitLab's answer, when GitLab creates none. The trigger's token is
# read anew each time (an apply may rotate it), into a file: on no command line and in no output.
try_build() {
  local code id
  code=$(curl -sS -o "$tmp/var" -w '%{http_code}' -H @"$tmp/auth" "$gitlab/projects/$trigger_project/variables/$trigger_key") &&
    [[ $code == 2?? ]] ||
    { echo "build-ci.sh: GitLab answered GET $gitlab/projects/$trigger_project/variables/$trigger_key with HTTP $code" >&2; return 1; }
  ( umask 077; jq -j '.value // empty' "$tmp/var" > "$tmp/trigger" ) && rm -f "$tmp/var"
  [ -s "$tmp/trigger" ] || { echo "build-ci.sh: tacplus-dev/looper's $trigger_key is empty" >&2; return 1; }
  code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -X POST --data-urlencode token@"$tmp/trigger" \
    --data-urlencode "ref=$1" --data-urlencode 'inputs%5Brepo%5D=cloud' --data-urlencode "inputs%5Bsha%5D=$(printf '0%.0s' {1..40})" \
    --data-urlencode 'inputs%5Bgates%5D=docs' --data-urlencode 'inputs%5Bwait%5D=60' "$api/trigger/pipeline") ||
    { rm -f "$tmp/trigger"; echo "build-ci.sh: cannot reach $api/trigger/pipeline" >&2; return 1; }
  rm -f "$tmp/trigger"
  id=$(jq -r '.id // empty' "$tmp/answer" 2>/dev/null) || id=
  if [[ $code != 2?? || ! $id =~ ^[0-9]+$ ]]; then
    echo "build-ci.sh: GitLab refused a manager's build on $1: HTTP $code $(head -c 300 "$tmp/answer")" >&2
    return 1
  fi
  echo "build-ci.sh: GitLab created a manager's build on $1, pipeline $id: cancelled"
  code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -X POST -H @"$tmp/auth" "$api/pipelines/$id/cancel") && [[ $code == 2?? ]] ||
    echo "build-ci.sh: warning: pipeline $id is not cancelled: HTTP $code $(head -c 300 "$tmp/answer")" >&2
}

commit=$(sed -n 's/^ *build_ci_commit *= *"\([0-9a-f]*\)"$/\1/p' "$stack")
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die "stacks/gitlab/main.tf names no full build_ci_commit: [$commit]"

# Match the stack's image override: revision 0103d6b includes looper#396.
if [[ ${1:-} == lint || ${1:-} == guard ]]; then
  sed 's/sha256:09c6dc06b59dcabf3e9537907aee9eddd6a4d9c353f1cf52661850fb7d0efffe/sha256:11cd19ee555b21080a2794dfdb36856a4b5e791fec15ca019b71e73e685ea3c7/g' "$copy" > "$tmp/rendered"
fi

case ${1:-} in
  check)
    fetch "$commit" "$tmp/looper"
    cmp -s "$tmp/looper" "$copy" ||
      die "stacks/gitlab/files/build.gitlab-ci.yml is not tacplus-dev/looper's ci/build.gitlab-ci.yml at $commit (ci/build-ci.sh update $commit)"
    echo "build-ci.sh: stacks/gitlab/files/build.gitlab-ci.yml is tacplus-dev/looper's ci/build.gitlab-ci.yml at $commit"
    ;;
  lint)
    [ -n "${GITLAB_TOKEN:-}" ] || die "no GITLAB_TOKEN (ci/lib.sh ci_gitlab)"
    ( umask 077; printf 'PRIVATE-TOKEN: %s\n' "$GITLAB_TOKEN" > "$tmp/auth" )
    jq -n --rawfile c "$tmp/rendered" '{content: $c}' > "$tmp/req"
    url=$api/ci/lint
    code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -H @"$tmp/auth" -H 'Content-Type: application/json' \
      --data-binary @"$tmp/req" "$url") || die "cannot reach $url"
    [[ $code == 2?? ]] || die "GitLab answered POST $url with HTTP $code: $(head -c 300 "$tmp/answer")"
    jq -e '.valid == true' "$tmp/answer" > /dev/null ||
      die "GitLab's lint refuses stacks/gitlab/files/build.gitlab-ci.yml: $(jq -r '(.errors // []) | join("; ")' "$tmp/answer")"
    jq -r '(.warnings // [])[] | "build-ci.sh: warning: \(.)"' "$tmp/answer"
    echo "build-ci.sh: GitLab's lint of tacplus-dev/build: stacks/gitlab/files/build.gitlab-ci.yml is valid"
    ;;
  update)
    [[ ${2:-} =~ ^[0-9a-f]{40}$ ]] || die "usage: ci/build-ci.sh update COMMIT (tacplus-dev/looper's, in full)"
    fetch "$2" "$tmp/looper"
    cp "$tmp/looper" "$copy"
    sed "s/^\( *build_ci_commit *= *\"\)[0-9a-f]*\"$/\1$2\"/" "$stack" > "$tmp/stack"
    cat "$tmp/stack" > "$stack"
    echo "build-ci.sh: stacks/gitlab/files/build.gitlab-ci.yml is tacplus-dev/looper's ci/build.gitlab-ci.yml at $2"
    ;;
  guard)
    shift
    [ $# -gt 0 ] || die "usage: ci/build-ci.sh guard CMD..."
    [ -n "${GITLAB_TOKEN:-}" ] || die "no GITLAB_TOKEN (ci/lib.sh ci_gitlab)"
    ( umask 077; printf 'PRIVATE-TOKEN: %s\n' "$GITLAB_TOKEN" > "$tmp/auth" )
    had=$(live "$tmp/before")
    if [ "$had" = 1 ] && cmp -s "$tmp/before" "$tmp/rendered"; then
      echo "build-ci.sh: tacplus-dev/build's main has the copy already: nothing to try"
      exec "$@"
    fi
    branch=build-ci-try-${CI_JOB_ID:-$$}
    jq -n --arg b "$branch" --arg a "$([ "$had" = 1 ] && echo update || echo create)" --rawfile c "$tmp/rendered" \
      --arg m "tacplus-dev/cloud: a manager's build tried on the gitlab stack's copy, then this branch deleted (#125)" \
      '{branch: $b, start_branch: "main", commit_message: $m, actions: [{action: $a, file_path: ".gitlab-ci.yml", content: $c}]}' > "$tmp/req"
    code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -H @"$tmp/auth" -H 'Content-Type: application/json' \
      --data-binary @"$tmp/req" "$api/repository/commits") || die "cannot reach $api/repository/commits"
    [[ $code == 2?? ]] || die "GitLab answered POST $api/repository/commits with HTTP $code: $(head -c 300 "$tmp/answer")"
    tried=0; try_build "$branch" || tried=$?
    code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -X DELETE -H @"$tmp/auth" "$api/repository/branches/$branch") &&
      [[ $code == 2?? ]] || echo "build-ci.sh: warning: the scratch branch $branch is not deleted: HTTP $code $(head -c 300 "$tmp/answer")" >&2
    [ "$tried" = 0 ] ||
      die "GitLab creates no manager's build on stacks/gitlab/files/build.gitlab-ci.yml: not applied, tacplus-dev/build keeps its file"
    rc=0; "$@" || rc=$?
    now=$(live "$tmp/after")
    if [ "$now" = "$had" ] && { [ "$now" = 0 ] || cmp -s "$tmp/before" "$tmp/after"; }; then
      echo "build-ci.sh: tacplus-dev/build's .gitlab-ci.yml is as it was"
      exit "$rc"
    fi
    if try_build main; then
      echo "build-ci.sh: GitLab creates a manager's build on tacplus-dev/build's new .gitlab-ci.yml"
      exit "$rc"
    fi
    [ "$had" = 1 ] || die "GitLab creates no manager's build on tacplus-dev/build's main, and it had no file before to write back"
    jq -n --rawfile c "$tmp/before" \
      --arg m "tacplus-dev/cloud: the previous .gitlab-ci.yml back: GitLab created no manager's build on the gitlab stack's (#125)" \
      '{branch: "main", encoding: "text", content: $c, commit_message: $m}' > "$tmp/req"
    code=$(curl -sS -o "$tmp/answer" -w '%{http_code}' -X PUT -H @"$tmp/auth" -H 'Content-Type: application/json' \
      --data-binary @"$tmp/req" "$api/repository/files/.gitlab-ci.yml") || die "cannot reach $api/repository/files/.gitlab-ci.yml"
    [[ $code == 2?? ]] ||
      die "GitLab creates no manager's build on tacplus-dev/build's main, and refused the previous file back: HTTP $code $(head -c 300 "$tmp/answer")"
    die "GitLab creates no manager's build on tacplus-dev/build's main: the previous .gitlab-ci.yml is written back"
    ;;
  *) die "usage: ci/build-ci.sh check | lint | update COMMIT | guard CMD..." ;;
esac
