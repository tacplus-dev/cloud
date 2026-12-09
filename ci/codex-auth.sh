#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
# Copy the protected GitLab variable to Secret Manager only when its value changes.
set -euo pipefail
project=tacplus-ci
write_secret() {
  local secret=$1 value=$2 versions new_hash old_hash
  if [ -z "$value" ]; then
    echo "$secret: variable is unset; skipping"
    return
  fi
  # A failed list or access is an error, not evidence that a version is absent.
  versions=$(gcloud secrets versions list "$secret" --project="$project" --limit=1 --format='value(name)')
  new_hash=$(printf '%s' "$value" | sha256sum | cut -d ' ' -f 1)
  if [ -n "$versions" ]; then
    old_hash=$(gcloud secrets versions access latest --secret="$secret" --project="$project" | sha256sum | cut -d ' ' -f 1)
    if [ "$new_hash" = "$old_hash" ]; then
      echo "$secret: latest version is unchanged"
      return
    fi
  fi
  printf '%s' "$value" | gcloud secrets versions add "$secret" --project="$project" --data-file=- >/dev/null
  echo "$secret: added a version"
}
if [ "${1:-}" = looper-heartbeat-url ]; then
  write_secret looper-heartbeat-url "${LOOPER_HEARTBEAT_URL:-}"
  exit
fi
write_secret codex-auth "${CODEX_AUTH_JSON_B64:-}"
write_secret hub-sign-in "${HUB_SIGN_IN_CODE:-}"
write_secret project-gitlab-token "${PROJECT_GITLAB_TOKEN:-}"
