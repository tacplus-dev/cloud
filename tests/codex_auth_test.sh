#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
cat > "$t/gcloud" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$CALLS"
case "$1 $2 $3" in
  'iam workload-identity-pools create-cred-config'|'auth login --cred-file='*|'config get account') ;;
  'secrets versions list') [ "$4" != "${MISSING:-}" ] || exit 1; [ "${FAIL_LIST:-}" != 1 ] || exit 1; [ ! -f "$OLD" ] || echo version ;;
  'secrets versions access') [ "${FAIL_ACCESS:-}" != 1 ] || exit 1; cat "$OLD" ;;
  'secrets versions add') cat > "$ADDED" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$t/gcloud"
export PATH="$t:$PATH" CALLS="$t/calls" OLD="$t/old" ADDED="$t/added"
unset CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN
export LOOPER_HEARTBEAT_URL=$RANDOM-$RANDOM
export GCP_ID_TOKEN=test GCP_WIF_PROVIDER=test GCP_DEPLOY_SA=test ci_tmp="$t"
ln -s "$here" "$t/src"
job() (
  cd "$t"
  yq -er ".[\"$1\"].script[]" src/ci/gitlab-project.gitlab-ci.yml | bash -eu -o pipefail
)
# First protected pipeline: only the heartbeat variable is set; apply:ci has yet to create its secret.
MISSING=looper-heartbeat-url job codex-auth > "$t/first"
[ ! -e "$CALLS" ]
# apply:ci has now created the empty secret.
job looper-heartbeat-url > "$t/post"
grep -q '^auth login ' "$CALLS"
grep -Fxq 'looper-heartbeat-url: added a version' "$t/post"
cmp "$ADDED" <(printf '%s' "$LOOPER_HEARTBEAT_URL")
mv "$ADDED" "$OLD"
# Second protected pipeline, with the same heartbeat. Even if the other credentials are supplied
# to the post-apply job, only the lint job may write them.
job codex-auth >> "$t/first"
CODEX_AUTH_JSON_B64=test HUB_SIGN_IN_CODE=test PROJECT_GITLAB_TOKEN=test job looper-heartbeat-url > "$t/second"
grep -Fxq 'looper-heartbeat-url: latest version is unchanged' "$t/second"
[ ! -e "$ADDED" ]
[ "$(grep -c 'secrets versions add ' "$CALLS")" = 1 ]
if grep -Eq 'codex-auth|hub-sign-in|project-gitlab-token' "$CALLS" || grep -qF "$LOOPER_HEARTBEAT_URL" "$CALLS" "$t/first" "$t/post" "$t/second"; then exit 1; fi
rm "$CALLS"

out=$(env -u CODEX_AUTH_JSON_B64 -u HUB_SIGN_IN_CODE -u PROJECT_GITLAB_TOKEN -u LOOPER_HEARTBEAT_URL "$here/ci/codex-auth.sh")
[ "$out" = "$(printf '%s\n' 'codex-auth: variable is unset; skipping' 'hub-sign-in: variable is unset; skipping' 'project-gitlab-token: variable is unset; skipping')" ]
[ "$(env -u LOOPER_HEARTBEAT_URL "$here/ci/codex-auth.sh" looper-heartbeat-url)" = 'looper-heartbeat-url: variable is unset; skipping' ]
[ ! -e "$CALLS" ]
for var in CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN LOOPER_HEARTBEAT_URL; do
  unset CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN LOOPER_HEARTBEAT_URL
  export "$var=$(printf '%s%s' 'fake' 'value')"
  writer=("$here/ci/codex-auth.sh")
  if [ "$var" = LOOPER_HEARTBEAT_URL ]; then writer+=(looper-heartbeat-url); fi
  rm -f "$OLD" "$ADDED" "$CALLS" "$t/out"
  "${writer[@]}" >> "$t/out"
  cmp "$ADDED" <(printf '%s' "${!var}")
  cp "$ADDED" "$OLD"
  rm "$ADDED"
  "${writer[@]}" >> "$t/out"
  [ ! -e "$ADDED" ]
  printf '%s' different > "$OLD"
  "${writer[@]}" >> "$t/out"
  [ -e "$ADDED" ]
  rm "$ADDED"
  if FAIL_LIST=1 "${writer[@]}" >> "$t/out" 2>&1; then exit 1; fi
  if FAIL_ACCESS=1 "${writer[@]}" >> "$t/out" 2>&1; then exit 1; fi
  [ ! -e "$ADDED" ]
  if grep -qF "${!var}" "$CALLS" "$t/out"; then exit 1; fi
  case $var in CODEX_AUTH_JSON_B64) secret=codex-auth ;; HUB_SIGN_IN_CODE) secret=hub-sign-in ;; PROJECT_GITLAB_TOKEN) secret=project-gitlab-token ;; LOOPER_HEARTBEAT_URL) secret=looper-heartbeat-url ;; esac
  if MISSING="$secret" "${writer[@]}" >> "$t/out" 2>&1; then
    echo "writer reported success for missing $secret"
    exit 1
  fi
  [ ! -e "$ADDED" ]
  grep -q "secrets versions add $secret " "$CALLS"
done
echo 'secret writer tests passed'
