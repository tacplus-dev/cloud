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
  'secrets versions list') [ "${FAIL_LIST:-}" != 1 ] || exit 1; [ ! -f "$OLD" ] || echo version ;;
  'secrets versions access') [ "${FAIL_ACCESS:-}" != 1 ] || exit 1; cat "$OLD" ;;
  'secrets versions add') cat > "$ADDED" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$t/gcloud"
export PATH="$t:$PATH" CALLS="$t/calls" OLD="$t/old" ADDED="$t/added"
out=$(env -u CODEX_AUTH_JSON_B64 -u HUB_SIGN_IN_CODE "$here/ci/codex-auth.sh")
[ "$out" = "$(printf '%s\n%s' 'codex-auth: variable is unset; skipping' 'hub-sign-in: variable is unset; skipping')" ] && [ ! -e "$CALLS" ]
for var in CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE; do
  unset CODEX_AUTH_JSON_B64 HUB_SIGN_IN_CODE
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
  if FAIL_LIST=1 "$here/ci/codex-auth.sh" > "$t/out" 2>&1; then exit 1; fi
  if FAIL_ACCESS=1 "$here/ci/codex-auth.sh" > "$t/out" 2>&1; then exit 1; fi
  [ ! -e "$ADDED" ]
  if grep -F "${!var}" "$CALLS" "$t/out"; then exit 1; fi
  if [ "$var" = CODEX_AUTH_JSON_B64 ]; then secret=codex-auth; else secret=hub-sign-in; fi
  grep -q "secrets versions add $secret " "$CALLS"
done
echo 'secret writer tests passed'
