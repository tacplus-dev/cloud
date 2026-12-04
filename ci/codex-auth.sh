#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
# Copy the protected GitLab variable to Secret Manager only when its value changes.
set -euo pipefail
if [ -z "${CODEX_AUTH_JSON_B64:-}" ]; then
  echo 'codex-auth: variable is unset; skipping'
  exit 0
fi
project=tacplus-ci
secret=codex-auth
# A failed list or access is an error, not evidence that a version is absent.
versions=$(gcloud secrets versions list "$secret" --project="$project" --limit=1 --format='value(name)')
new_hash=$(printf '%s' "$CODEX_AUTH_JSON_B64" | sha256sum | cut -d ' ' -f 1)
if [ -n "$versions" ]; then
  old_hash=$(gcloud secrets versions access latest --secret="$secret" --project="$project" | sha256sum | cut -d ' ' -f 1)
  if [ "$new_hash" = "$old_hash" ]; then
    echo 'codex-auth: latest version is unchanged'
    exit 0
  fi
fi
printf '%s' "$CODEX_AUTH_JSON_B64" | gcloud secrets versions add "$secret" --project="$project" --data-file=- >/dev/null
echo 'codex-auth: added a version'
