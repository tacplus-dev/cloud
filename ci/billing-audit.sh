#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The audit job's billing report (#171): hub-audit queries the authorized view of the standard usage cost export in
# QUERY_PROJECT, once modules/settings' billing_export.view_ready is true. The partition filter bounds the scan by
# export day (the table's _PARTITIONTIME): late postings land in later partitions, so the window runs to now.
# maximumBytesBilled caps the scan whatever the plan. Each run re-reports the last DAYS complete Denver calendar days
# so late postings update them: the newest day is provisional, the oldest gets its last report. A project-day with no
# export rows has no amount. Currencies stay separate, including for the NAT and regional ghcr/Go/Maven cache SKUs (#134).
# Amounts go only to billing.json and billing.md in the developer artifact. The hub pastes audit.md into public issues:
# it and audit.json get the read's status alone. AUDIT_NOW (epoch seconds) and BIGQUERY_API set the clock and API for tests.
#
#   ci/billing-audit.sh DIR QUERY_PROJECT LOCATION DATASET VIEW READY DAYS MAX_BYTES PROJECT...
set -uo pipefail
usage() { echo 'usage: ci/billing-audit.sh DIR QUERY_PROJECT LOCATION DATASET VIEW true|false DAYS(1..14) MAX_BYTES PROJECT...' >&2; exit 2; }
[ $# -ge 9 ] || usage
out=$1 project=$2 location=$3 dataset=$4 view=$5 ready=$6 days=$7 cap=$8
shift 8
[[ $ready == true || $ready == false ]] && [[ $days =~ ^([1-9]|1[0-4])$ && $cap =~ ^[1-9][0-9]*$ ]] || usage
[[ $project =~ ^[a-zA-Z0-9_-]+$ && $dataset =~ ^[a-zA-Z0-9_]+$ && $view =~ ^[a-zA-Z0-9_]+$ ]] || usage
mkdir -p "$out" || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
now=${AUDIT_NOW:-$(date -u +%s)}
end=$(date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ) && today=$(TZ=America/Denver date -d "@$now" +%F) || exit 2
# Do date arithmetic on the Denver calendar date: a Denver day can have 23 or 25 hours.
window=$(jq -nc --arg today "$today" --argjson n "$days" '($today + "T00:00:00Z" | fromdateiso8601) as $t
  | [range($n; 0; -1) | ($t - . * 86400) | strftime("%Y-%m-%d")]') || exit 1
banner="PRIVATE (#171): actual charges. Never paste into an issue; the job artifact is for project members only."

# reports [WHY]: render the private Markdown from billing.json, then add only the public fields to the hub's report.
reports() {
  jq -r --arg banner "$banner" '
    def amount: if . == null then "—" else (. * 100 | round) as $c | ($c | fabs) as $a
      | (if $c < 0 then "-" else "" end) + "\(($a / 100) | floor).\((100 + ($a % 100)) | tostring | .[1:])" end;
    def row: map(tostring | gsub("\\|"; "\\|")) | "| " + join(" | ") + " |";
    $banner, "", if .status != "read" then "\(.status): \(.why)" else
      "Window (\(.timezone)): \(.days | join(", ")). \(.provisional)",
      "Latest export: \(.latest_export // "none"). Bytes processed: \(.bytes_processed // "unknown") (cap \(.bytes_cap)).",
      (if all(.totals[]; .status == "missing") then "No export rows. The export may not have caught up." else empty end),
      "", "## Totals", "", "| day | project | currency | pre-credit cost | credits | net | latest export | status |",
      "| --- | --- | --- | ---: | ---: | ---: | --- | --- |",
      (.totals[] | [.day, .project, (.currency // "—"), (.cost, .credits, .net | amount), (.latest_export // "—"),
        (if .status == "missing" then "missing (no export rows)" else .status end)] | row),
      "", "## NAT and cache by project and SKU (#134)", "",
      "| day | project | service | SKU ID | SKU | currency | pre-credit cost | credits | net | latest export |",
      "| --- | --- | --- | --- | --- | --- | ---: | ---: | ---: | --- |",
      (.nat_and_cache[] | [.day, .project, .service, .sku_id, .sku, .currency, (.cost, .credits, .net | amount), .latest_export] | row)
    end' "$out/billing.json" > "$out/billing.md" || return 1
  jq --argjson days "$window" '{status, days: $days, latest_export,
    missing: (if .status == "read" then [.totals[] | select(.status == "missing")] | length else null end), file: "billing.md"}' \
    "$out/billing.json" > "$tmp/status" || return 1
  if [ -f "$out/audit.json" ]; then
    jq --slurpfile s "$tmp/status" '.billing = $s[0]' "$out/audit.json" > "$tmp/audit.json" && mv "$tmp/audit.json" "$out/audit.json" || return 1
  fi
  if [ -f "$out/audit.md" ]; then
    jq -r --arg job "${CI_JOB_URL:-}" --arg why "${1:-}" '
      "", "## Billing (#171)", "", "Status: \(.status)\(if $why == "" then "" else ". " + $why end)",
      "Window (America/Denver): \(.days | join(", ")). Latest export: \(.latest_export // "none"). Missing project-days: \(.missing // "unknown").",
      "See billing.md in the artifact from this job for amounts (developer access).", (if $job != "" then "Job: " + $job else empty end)' \
      "$tmp/status" >> "$out/audit.md" || return 1
  fi
}
# failed WHY [PUBLIC_WHY]: record the refusal in both reports. Never copy a response body, partial rows or gcloud's stderr.
failed() {
  jq -n --arg why "$1" '{status: "error", why: $why}' > "$out/billing.json" && reports "${2:-$1}"
  exit 1
}
if [ "$ready" = false ]; then
  why="The export view is not made yet. modules/settings billing_export.view_ready stays false until the billing account's standard usage cost export is activated (README, The billing export)."
  jq -n --arg why "$why" '{status: "not_configured", why: $why}' > "$out/billing.json" && reports "$why"
  exit $?
fi

if token=$(gcloud auth print-access-token 2>/dev/null) && [ -n "$token" ]; then
  ( umask 077; printf 'Authorization: Bearer %s\n' "$token" > "$tmp/auth" ) || failed 'Cannot write the authorization header.'
else
  failed 'gcloud could not obtain an access token for BigQuery.'
fi
unset token
sql=$(cat <<SQL
WITH days AS (
  SELECT day, TIMESTAMP(day, 'America/Denver') AS day_start, TIMESTAMP(DATE_ADD(day, INTERVAL 1 DAY), 'America/Denver') AS day_end
  FROM UNNEST(GENERATE_DATE_ARRAY(DATE_SUB(DATE(@now, 'America/Denver'), INTERVAL @days DAY), DATE_SUB(DATE(@now, 'America/Denver'), INTERVAL 1 DAY))) AS day
)
SELECT CAST(d.day AS STRING) AS day, c.project_id, c.service, c.sku_id, c.sku, c.currency,
  CAST(SUM(CAST(c.cost AS NUMERIC)) AS STRING) AS cost, CAST(SUM(CAST(c.credits AS NUMERIC)) AS STRING) AS credits,
  FORMAT_TIMESTAMP('%Y-%m-%dT%H:%M:%SZ', MAX(c.export_time)) AS latest_export
FROM \`$project.$dataset.$view\` AS c
JOIN days AS d ON c.usage_start_time >= d.day_start AND c.usage_start_time < d.day_end
WHERE c.partition_time >= TIMESTAMP_SUB(TIMESTAMP(DATE_SUB(DATE(@now, 'America/Denver'), INTERVAL @days DAY), 'America/Denver'), INTERVAL 1 DAY)
  AND c.partition_time < TIMESTAMP_ADD(@now, INTERVAL 1 DAY)
GROUP BY day, project_id, service, sku_id, sku, currency
SQL
)
jq -n --arg q "$sql" --arg loc "$location" --arg cap "$cap" --arg now "$end" --arg days "$days" '
  {query: $q, useLegacySql: false, location: $loc, maximumBytesBilled: $cap, timeoutMs: 60000, maxResults: 1000,
   parameterMode: "NAMED", queryParameters: [{name: "now", parameterType: {type: "TIMESTAMP"}, parameterValue: {value: $now}},
     {name: "days", parameterType: {type: "INT64"}, parameterValue: {value: $days}}]}' > "$tmp/body" || exit 1
url=${BIGQUERY_API:-https://bigquery.googleapis.com}/bigquery/v2/projects/$project/queries
args=(-X POST -H 'Content-Type: application/json' --data-binary @"$tmp/body" "$url")
job='' page='' bytes=null
: > "$tmp/rows"
for ((n=1; n<=100; n++)); do
  code=$(curl -sS -o "$tmp/page" -w '%{http_code}' -H @"$tmp/auth" "${args[@]}" 2>/dev/null) || failed 'BigQuery request failed.'
  if [ "$code" != 200 ] || ! jq -e 'type == "object" and .error == null' "$tmp/page" >/dev/null 2>&1; then
    why=$(jq -r --rawfile auth "$tmp/auth" '.error.message | strings | split($auth | ltrimstr("Authorization: Bearer ") | rtrimstr("\n")) | join("[redacted]") | .[:300]' "$tmp/page" 2>/dev/null)
    # A conversion error can quote the value it could not cast. Keep numeric literals in the private diagnostic only.
    public=$(jq -nr --arg why "$why" '$why | gsub("(?<![A-Za-z0-9_])[+-]?(?:[0-9]+(?:[.][0-9]+)?|[.][0-9]+)(?:[eE][+-]?[0-9]+)?"; "[redacted]")')
    failed "BigQuery HTTP $code${why:+: $why}" "BigQuery HTTP $code${public:+: $public}"
  fi
  complete=$(jq -r .jobComplete "$tmp/page")
  case $complete in
    true)
      if jq -e '.schema.fields' "$tmp/page" >/dev/null; then
        jq '[.schema.fields[].name]' "$tmp/page" > "$tmp/fields" || failed 'Invalid BigQuery schema.'
      fi
      if jq -e '.rows | length > 0' "$tmp/page" >/dev/null; then
        jq -c --slurpfile fields "$tmp/fields" '
          .rows[].f | map(.v) as $values | $fields[0] | if length != ($values | length) then error("row width")
          else to_entries | map({key: .value, value: $values[.key]}) | from_entries end' "$tmp/page" >> "$tmp/rows" 2>/dev/null || failed 'Invalid BigQuery rows or schema.'
      fi
      bytes=$(jq -r --argjson prev "$bytes" '(.totalBytesProcessed // $prev) | if . == null then null else tonumber end' "$tmp/page") || failed 'Invalid BigQuery byte count.'
      page=$(jq -r '.pageToken // empty' "$tmp/page")
      [ -n "$page" ] || break ;;
    false) ;; # Poll the same results page again.
    *) failed 'BigQuery did not report whether the job completed.' ;;
  esac
  [ "$n" -lt 100 ] || failed 'BigQuery results exceeded 100 requests.'
  job=$(jq -r --arg prev "$job" '.jobReference.jobId // $prev' "$tmp/page")
  [[ $job =~ ^[A-Za-z0-9_-]+$ ]] || failed 'BigQuery did not return a valid job ID.'
  args=(-G "$url/$job" --data-urlencode "location=$location" --data-urlencode maxResults=1000 --data-urlencode timeoutMs=60000)
  [ -z "$page" ] || args+=(--data-urlencode "pageToken=$page")
done

jq -s --arg now "$end" --argjson days "$window" --argjson cap "$cap" --argjson bytes "$bytes" --args '
  def six: . * 1000000 | round / 1000000;
  def amounts: (map(.cost) | add) as $c | (map(.credits) | add) as $cr
    | {cost: ($c | six), credits: ($cr | six), net: ($c + $cr | six), latest_export: (map(.latest_export) | max)};
  $ARGS.positional as $projects
  | map(select((.project_id | IN($projects[])) and (.day | IN($days[]))) | .project = .project_id | .cost |= tonumber | .credits |= (. // 0 | tonumber)) as $rows
  | ($rows | group_by(.day, .project) | INDEX(.[]; .[0].day + "/" + .[0].project)) as $groups
  | {status: "read", timezone: "America/Denver", now: $now, days: $days, bytes_cap: $cap, bytes_processed: $bytes,
     latest_export: ($rows | map(.latest_export) | max),
     totals: [$days | reverse[] as $day | $projects[] as $project | {day: $day, project: $project} as $key
       | $groups[$day + "/" + $project] | if . == null then
           $key + {status: "missing", currency: null, cost: null, credits: null, net: null, latest_export: null}
         else group_by(.currency)[] | $key + {status: "rows", currency: .[0].currency} + amounts end],
     provisional: "The newest day is provisional (late postings). The oldest day in the window gets its last report.",
     nat_and_cache: ($rows | map(select((.sku // "" | test("\\bNAT\\b")) or .service == "Artifact Registry"))
       | group_by(.day, .project, .service, .sku_id, .sku, .currency) | map((.[0] | {day, project, service, sku_id, sku, currency}) + amounts)
       | sort_by((.day as $day | -($days | index($day))), .project, -.net)),
     match: "sku ~ \\bNAT\\b or service Artifact Registry"}' "$@" < "$tmp/rows" > "$out/billing.json" 2>/dev/null || failed 'Cannot decode BigQuery billing results.'
reports
