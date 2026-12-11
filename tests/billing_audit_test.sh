#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests the audit's billing query (#171) against a stub gcloud and BigQuery (tests/stub/billing-audit and
# tests/fixtures/billing-audit). All fixture values are synthetic. Three complete Denver days across the fall clock
# change, including a missing project-day, a real zero, two currencies and late postings on a second page; the window,
# byte cap, authorized view and partition filter sent to BigQuery; a refused token or query and an export still off.
# Only billing.md and billing.json may contain amounts. The public report gets the status, even after a failed read.
# The arguments come from a temporary modules/settings fixture, independent of the live billing export's readiness.
#
#   tests/billing_audit_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
failed() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
check() { local what=$1; shift; if "$@" >/dev/null; then ok "$what"; else failed "$what"; fi; }
export STUB_BILLING=$here/tests/fixtures/billing-audit PATH=$here/tests/stub/billing-audit:$PATH
export AUDIT_NOW=1793682000 BIGQUERY_API=http://bigquery.stub CI_JOB_URL=https://gitlab.example/jobs/171
view=(tacplus-ci us-central1 billing_tacplus tacplus_costs)
projects=(tacplus-bootstrap tacplus-ci tacplus-dev)
audit() { # audit SCENARIO READY: run it alongside a hub report; keep the log, outputs and exit status of each run.
  export STUB_SCENARIO=$1 STUB_LOG=$work/$1/log
  out=$work/$1/out
  mkdir -p "$out"
  : > "$STUB_LOG"
  echo '# Hub report' > "$out/audit.md"
  echo '{"findings":[]}' > "$out/audit.json"
  "$here/ci/billing-audit.sh" "$out" "${view[@]}" "$2" 3 1073741824 "${projects[@]}" > "$out/../stdout" 2> "$out/../stderr"
  rc=$?
}
banner="PRIVATE (#171): actual charges. Never paste into an issue; the job artifact is for project members only."
j() { jq -e "$1" "$out/billing.json" >/dev/null; }
audit off false
if [ "$rc" = 0 ] && [ ! -s "$STUB_LOG" ] && j '.status == "not_configured" and (.why | contains("view_ready"))' &&
  grep -q 'The billing export' "$out/billing.md" && grep -q not_configured "$out/audit.md" &&
  jq -e '.billing.status == "not_configured"' "$out/audit.json" >/dev/null; then
  ok "view_ready false: both reports explain why, with no token or query request"
else failed "view_ready false: exit $rc"; fi

audit normal true
check "the completed billing read passes" test "$rc" = 0
check "three complete Denver days, oldest first, and the query's bytes once across pages" j '
  .status == "read" and .timezone == "America/Denver" and .now == "2026-11-03T05:00:00Z"
  and .days == ["2026-10-30","2026-10-31","2026-11-01"] and .bytes_cap == 1073741824 and .bytes_processed == 65536
  and .latest_export == "2026-11-03T03:04:05Z" and (.provisional | contains("last report"))'
check "nine project-days, newest first, two currencies kept separate for one" j '
  (.totals | length) == 10 and ([.totals[].day] == ([.totals[].day] | sort | reverse))
  and ([.totals[] | [.project,.day]] | unique | length) == 9
  and ([.totals[].project] | unique) == ["tacplus-bootstrap","tacplus-ci","tacplus-dev"]
  and ([.totals[] | select(.day == "2026-11-01" and .project == "tacplus-ci") | [.currency,.net]] == [["EUR",9],["USD",16.111111]])'
check "bootstrap's missing day has null amounts, while dev's offsetting charges are zero" j '
  [.totals[] | select(.status == "missing")] == [{day:"2026-11-01",project:"tacplus-bootstrap",status:"missing",
    currency:null,cost:null,credits:null,net:null,latest_export:null}]
  and any(.totals[]; .day == "2026-10-30" and .project == "tacplus-dev" and .status == "rows"
    and .currency == "USD" and .cost == 0 and .credits == 0 and .net == 0)'
check "pre-credit cost, negative credits and net round to six decimals after summing, with the latest posting" j '
  any(.totals[]; .day == "2026-11-01" and .project == "tacplus-ci" and .currency == "USD" and .status == "rows"
    and .cost == 17.927468 and .credits == -1.816357 and .net == 16.111111 and .latest_export == "2026-11-03T03:04:05Z")'
check "NAT and Artifact Registry SKUs across pages, ordered by day, project and net, excluding compute cores" j '
  [.nat_and_cache[] | [.day,.project,.sku_id,.currency,.net]] ==
   [["2026-11-01","tacplus-ci","NAT-1","USD",13.111111],["2026-11-01","tacplus-ci","AR-1","EUR",9],
    ["2026-11-01","tacplus-dev","AR-1","USD",7],["2026-10-30","tacplus-dev","AR-1","USD",5]]
  and (.nat_and_cache[0] | .cost == 14.802468 and .credits == -1.691357 and .latest_export == "2026-11-03T03:04:05Z")
  and .match == "sku ~ \\bNAT\\b or service Artifact Registry"'
check "one token and one query, then poll and read the second page" test "$(cat "$STUB_LOG")" = \
  $'gcloud auth print-access-token\ncurl POST query\ncurl GET results\ncurl GET results.page-2'
check "BigQuery request has the string byte cap, location, standard SQL, timeout, result limit and typed parameters" \
  jq -e 'del(.query) == {maximumBytesBilled:"1073741824", location:"us-central1", useLegacySql:false,
    timeoutMs:60000, maxResults:1000, parameterMode:"NAMED", queryParameters:[
    {name:"now",parameterType:{type:"TIMESTAMP"},parameterValue:{value:"2026-11-03T05:00:00Z"}},
    {name:"days",parameterType:{type:"INT64"},parameterValue:{value:"3"}}]}' "$STUB_LOG.body"
if jq -e '.query | contains("FROM `tacplus-ci.billing_tacplus.tacplus_costs` AS c")
    and contains("DATE(@now, '\''America/Denver'\'')") and contains("INTERVAL @days DAY")
    and contains("ON c.usage_start_time >= d.day_start AND c.usage_start_time < d.day_end")
    and contains("WHERE c.partition_time >= TIMESTAMP_SUB(") and contains("AND c.partition_time < TIMESTAMP_ADD(@now, INTERVAL 1 DAY)")' "$STUB_LOG.body" >/dev/null; then
  ok "the authorized view, Denver usage days and both export partition bounds are in the query"
else failed "the SQL sent to BigQuery"; fi
check "billing.md starts with the private artifact banner" test "$(head -1 "$out/billing.md")" = "$banner"
if grep -qF '| tacplus-bootstrap | — | — | — | — | — | missing (no export rows) |' "$out/billing.md" &&
  grep -qF '| tacplus-dev | USD | 0.00 | 0.00 | 0.00 |' "$out/billing.md" &&
  grep -qF '| tacplus-ci | USD | 17.93 | -1.82 | 16.11 |' "$out/billing.md" &&
  grep -qF '| tacplus-ci | Networking | NAT-1 | Cloud NAT gateway data processing | USD | 14.80 | -1.69 | 13.11 |' "$out/billing.md"; then
  ok "billing.md distinguishes missing from zero, with two decimal places in both tables"
else failed "private Markdown tables"; fi
if jq -e '. == {findings:[],billing:{status:"read",days:["2026-10-30","2026-10-31","2026-11-01"],
    latest_export:"2026-11-03T03:04:05Z",missing:1,file:"billing.md"}}' "$out/audit.json" >/dev/null &&
  grep -qF '# Hub report' "$out/audit.md" && grep -qF '## Billing (#171)' "$out/audit.md" && grep -qF 'Status: read' "$out/audit.md" &&
  grep -qF '2026-10-30, 2026-10-31, 2026-11-01' "$out/audit.md" && grep -qF '2026-11-03T03:04:05Z' "$out/audit.md" &&
  grep -qF 'Missing project-days: 1' "$out/audit.md" && grep -qF 'developer access' "$out/audit.md" &&
  grep -qF "Job: $CI_JOB_URL" "$out/audit.md"; then
  ok "the hub keeps its report and gets the status, window, export time, missing count and artifact reference"
else failed "public status"; fi
# Check every raw fixture amount and its two-decimal display, plus the amounts produced by aggregation.
jq -r '.rows[].f | .[6,7].v' "$STUB_BILLING"/normal/results*.json > "$work/amounts"
jq -r '(.totals[], .nat_and_cache[]) | .cost, .credits, .net | numbers | select(. != 0) | tostring | select(contains("."))' "$out/billing.json" >> "$work/amounts"
awk '{printf "%.2f\n", $1}' "$work/amounts" > "$work/display"
if grep -qF -f "$work/amounts" -f "$work/display" "$out"/audit.{json,md} "$out/../stdout" "$out/../stderr"; then failed "an amount escaped the private report"
else ok "fixture and aggregate amounts stay out of the public files and the job log"; fi
if grep -RqF outside-project "$out"; then failed "out-of-scope project in the report"; else ok "out-of-scope rows are ignored"; fi

audit empty true
if [ "$rc" = 0 ] && j '.status == "read" and .latest_export == null and .nat_and_cache == [] and (.totals | length) == 9
  and all(.totals[]; .status == "missing" and .net == null)' && grep -q 'may not have caught up' "$out/billing.md"; then
  ok "a completed export with no rows reports every project-day as missing"
else failed "empty export: exit $rc"; fi

audit limit true
if [ "$rc" = 1 ] && j '.status == "error" and (.why | contains("bytesBilledLimitExceeded"))' &&
  grep -q bytesBilledLimitExceeded "$out/billing.md" && grep -q bytesBilledLimitExceeded "$out/audit.md" &&
  jq -e '.billing.status == "error" and .billing.missing == null' "$out/audit.json" >/dev/null; then
  ok "HTTP 400 bytesBilledLimitExceeded fails the read and reaches both reports"
else failed "bytes limit: exit $rc"; fi
audit token true
if [ "$rc" = 1 ] && j '.status == "error" and (.why | contains("token"))' && [ "$(cat "$STUB_LOG")" = "gcloud auth print-access-token" ]; then
  ok "a token refusal is reported before any query"
else failed "token refusal: exit $rc"; fi
mkdir -p "$work/fixtures/refused" "$work/fixtures/pending"
jq '. + {jobReference:{jobId:"job-171"}}' "$STUB_BILLING/normal/results.json" > "$work/fixtures/refused/query.json"
jq -n '{error:{message:("Invalid NUMERIC value 12.34567891; results refused: " + ("x" * 400))}}' > "$work/fixtures/refused/results.page-2.json"
STUB_BILLING=$work/fixtures audit refused true
if [ "$rc" = 1 ] && j '.status == "error" and (has("totals") | not) and (.why | ltrimstr("BigQuery HTTP 200: ") | length) == 300 and (.why | contains("12.34567891"))' &&
  grep -q 'results refused' "$out/audit.md" && ! grep -qF '12.34567891' "$out"/audit.{md,json}; then
  ok "a second-page error object on HTTP 200 discards partial amounts and bounds the diagnostic"
else failed "refused second page: exit $rc"; fi
cp "$STUB_BILLING/normal/query.json" "$work/fixtures/pending/query.json"
cp "$work/fixtures/pending/query.json" "$work/fixtures/pending/results.json"
STUB_BILLING=$work/fixtures audit pending true
if [ "$rc" = 1 ] && j '.status == "error" and (.why | contains("100 requests"))' && [ "$(grep -c '^curl ' "$STUB_LOG")" = 100 ]; then
  ok "an unfinished job stops after 100 requests including the POST"
else failed "unfinished query: exit $rc"; fi
if grep -RqF stub-token "$work"/*/out "$work"/*/{stdout,stderr}; then failed "token in a report or the job log"; else ok "the token stays out of reports and stdout/stderr"; fi

bad_args() {
  local what=$1
  shift
  "$here/ci/billing-audit.sh" "$work/usage" "${view[@]}" "$@" > "$work/usage-log" 2>&1
  if [ "$?" = 2 ] && grep -q usage "$work/usage-log"; then ok "$what"; else failed "$what"; fi
}
bad_args "READY must be true or false" yes 3 100 p
for d in 0 15 text; do bad_args "DAYS $d: usage" false "$d" 100 p; done
for b in 0 -3 2.5 text; do bad_args "MAX_BYTES $b: usage" true 3 "$b" p; done
bad_args "no project: usage" true 3 100

mkdir -p "$work/repo/ci" "$work/repo/modules/settings"
cp "$here/ci/lib.sh" "$work/repo/ci/"
settings=$work/repo/modules/settings/main.tf
cat > "$settings" <<'HCL'
output "bootstrap" {
  value = {
    project = "tacplus-bootstrap"
  }
}
output "projects" {
  value = {
    ci  = { folder = "ci", project = "tacplus-ci", name = "tacplus ci" }
    dev = { folder = "dev", project = "tacplus-dev", name = "tacplus dev" }
  }
}
output "billing_export" {
  value = {
    dataset      = "billing_export"
    view_dataset = "billing_tacplus"
    view         = "tacplus_costs"
    location     = "us-central1"
    max_bytes    = 1073741824
    days         = 3
    view_ready   = false
  }
}
output "unrelated" {
  value = {
    view = "ignored"
  }
}
HCL
# shellcheck source=ci/lib.sh
args() { ci_tmp=$work && source "$work/repo/ci/lib.sh" && ci_billing; }
check "ci_billing reads the view, limits and projects from the settings fixture" test "$(args)" = \
  'tacplus-ci us-central1 billing_tacplus tacplus_costs false 3 1073741824 tacplus-bootstrap tacplus-ci tacplus-dev'
sed -i '/^    view  /d' "$settings"
if args > "$work/lib-out" 2> "$work/lib-err" || ! grep -q billing_export.view "$work/lib-err"; then failed "ci_billing accepted a missing view"
else ok "ci_billing names a missing field and ignores the same field outside billing_export"; fi
exit "$failed"
