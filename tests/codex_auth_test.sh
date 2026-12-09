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
  'secrets list --project=tacplus-ci')
    [ "${FAIL_SECRETS:-}" != 1 ] || exit 1
    pattern=${4#--filter=name.basename()~}
    for secret in codex-auth hub-sign-in project-gitlab-token looper-heartbeat-url looper-heartbeat-url-old; do
      if [ "$secret" != "${MISSING:-}" ] && [[ $secret =~ $pattern ]]; then echo "$secret"; fi
    done
    ;;
  'secrets versions list') [ "$4" != "${MISSING:-}" ] || exit 1; [ "${FAIL_LIST:-}" != 1 ] || exit 1; [ ! -f "$OLD" ] || echo version ;;
  'secrets versions access') [ "${FAIL_ACCESS:-}" != 1 ] || exit 1; cat "$OLD" ;;
  'secrets versions add') cat > "$ADDED" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$t/gcloud"
export PATH="$t:$PATH" CALLS="$t/calls" OLD="$t/old" ADDED="$t/added"
out=$(env -u CODEX_AUTH_JSON_B64 -u HUB_SIGN_IN_CODE -u PROJECT_GITLAB_TOKEN -u LOOPER_HEARTBEAT_URL "$here/ci/codex-auth.sh")
[ "$out" = "$(printf '%s\n' 'codex-auth: variable is unset; skipping' 'hub-sign-in: variable is unset; skipping' 'project-gitlab-token: variable is unset; skipping' 'looper-heartbeat-url: variable is unset; skipping')" ]
[ ! -e "$CALLS" ]
for var in CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN LOOPER_HEARTBEAT_URL; do
  unset CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN LOOPER_HEARTBEAT_URL
  export "$var=$(printf '%s%s' 'fake' 'value')"
  rm -f "$OLD" "$ADDED" "$CALLS" "$t/out"
  "$here/ci/codex-auth.sh" >> "$t/out"
  cmp "$ADDED" <(printf '%s' "${!var}")
  cp "$ADDED" "$OLD"
  rm "$ADDED"
  "$here/ci/codex-auth.sh" >> "$t/out"
  [ ! -e "$ADDED" ]
  printf '%s' different > "$OLD"
  "$here/ci/codex-auth.sh" >> "$t/out"
  [ -e "$ADDED" ]
  rm "$ADDED"
  if FAIL_LIST=1 "$here/ci/codex-auth.sh" >> "$t/out" 2>&1; then exit 1; fi
  if FAIL_ACCESS=1 "$here/ci/codex-auth.sh" >> "$t/out" 2>&1; then exit 1; fi
  [ ! -e "$ADDED" ]
  if grep -qF "${!var}" "$CALLS" "$t/out"; then exit 1; fi
  case $var in CODEX_AUTH_JSON_B64) secret=codex-auth ;; HUB_SIGN_IN_CODE) secret=hub-sign-in ;; PROJECT_GITLAB_TOKEN) secret=project-gitlab-token ;; LOOPER_HEARTBEAT_URL) secret=looper-heartbeat-url ;; esac
  grep -q "secrets versions add $secret " "$CALLS"
done
# First deploy: lint sees no secret, apply creates it, then the post-apply job can write and retry.
unset CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE PROJECT_GITLAB_TOKEN
export LOOPER_HEARTBEAT_URL=$RANDOM-$RANDOM
rm -f "$OLD" "$ADDED" "$CALLS"
MISSING=looper-heartbeat-url "$here/ci/codex-auth.sh" > "$t/first" 2>&1
[ "$(grep -F looper-heartbeat-url "$t/first")" = 'looper-heartbeat-url: secret does not exist; skipping' ]
[ ! -e "$ADDED" ]
if FAIL_SECRETS=1 "$here/ci/codex-auth.sh" >/dev/null 2>&1; then exit 1; fi
if MISSING=looper-heartbeat-url "$here/ci/codex-auth.sh" looper-heartbeat-url >/dev/null 2>&1; then exit 1; fi
# A set sign-in variable must not be written again by the post-apply job.
export HUB_SIGN_IN_CODE=$RANDOM
: > "$CALLS"
"$here/ci/codex-auth.sh" looper-heartbeat-url > "$t/post"
cmp "$ADDED" <(printf '%s' "$LOOPER_HEARTBEAT_URL")
mv "$ADDED" "$OLD"
"$here/ci/codex-auth.sh" looper-heartbeat-url >> "$t/post"
[ ! -e "$ADDED" ]
[ "$(grep -c 'secrets versions add ' "$CALLS")" = 1 ]
if grep -qF 'hub-sign-in' "$CALLS" || grep -qF "$LOOPER_HEARTBEAT_URL" "$CALLS" "$t/first" "$t/post"; then exit 1; fi
echo 'secret writer tests passed'
